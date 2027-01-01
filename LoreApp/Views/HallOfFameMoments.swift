import SwiftUI
import UIKit
import LoreCore

// Two Hall of Fame moments (rules and copy in LoreCore's HallOfFameMoments.swift):
//
// - `JanFirstPackView`: the pack, full screen. It's part of Year in Review (Ben, Dec 28 2026):
//   `YearPackCard` opens it there, all January, and it opens by itself once on January 1. The date,
//   "Happy new year" and your first name, and a matte paper pack (not foil) with the "lore."
//   wordmark, the year that ended, "Hall of Fame" and only the nights you marked. Slide to open (a
//   tap opens it too): the pack tears away and the nights rise and fan out as cards, each with its
//   orb. Tap one to lift it: its title, date and who was there. Then "Make the share card" (the
//   Hall of Fame card, through the iOS share sheet) and Done. Reduce Motion: a cross-fade, nothing
//   flies or tears.
// - `OnThisDayMemoryView`: what "A year ago tonight" opens. A small stack of the night's photos
//   that flips on tap, the orb, the date and neighborhood, the night's name, its route, who was
//   there, "Send to Ben and Jake" (the share sheet, never in-app Activity) and Open the night.
//
// `hallOfFameMoments` (on RootView) puts the pack up by itself once on January 1 at a calm moment,
// opens the memory screen when the push is tapped, and keeps the "On this day" push in step with
// your marks.

// MARK: - A Hall of Fame night, as these screens show it

struct HallOfFameMomentNight: Identifiable, Equatable {
    let id: String
    let title: String
    let day: String
    let person: String
    let stops: [String]
    let neighborhood: String?

    var friends: [String] { OnThisDay.friendNames(person: person) }
    var withLine: String? { OnThisDay.withNames(friends).map { "with \($0)" } }
    var dayLine: String { formatShareCardDay(day) ?? formatDateLabel(day) }
}

enum HallOfFameMomentData {
    /// The key `model.db.evenings` uses for `nightId` (marks and pushes may differ in case).
    static func key(_ nightId: String, in model: AppModel) -> String? {
        if model.db.evenings[nightId] != nil { return nightId }
        return model.db.evenings.keys.first { $0.lowercased() == nightId.lowercased() }
    }

    /// The year whose Jan 1 pack Year in Review holds (`JanFirstPack.reviewYear`), from your own
    /// marks. Only with one of its nights on this phone: a pack never opens empty.
    static func packYear(_ marks: [HallOfFameMark], model: AppModel, now: Date = Date(),
                         calendar: Calendar = .current) -> Int? {
        // Most of the year there's nothing to look for.
        guard JanFirstPack.year(now: now, calendar: calendar) != nil else { return nil }
        return JanFirstPack.reviewYear(now: now, calendar: calendar,
                                       marks: marks.filter { key($0.nightId, in: model) != nil })
    }

    /// The night's stops in timeline order, as its page shows them.
    static func stops(_ key: String, model: AppModel) -> [Venue] {
        let venues = (model.db.evenings[key]?.stopIds ?? []).compactMap { model.db.items[$0] }
        return venues.sorted { nightTimelineKey($0.timeMinutes ?? 20 * 60) < nightTimelineKey($1.timeMinutes ?? 20 * 60) }
    }

    static func night(_ nightId: String, model: AppModel) -> HallOfFameMomentNight? {
        guard let key = key(nightId, in: model), let ev = model.db.evenings[key] else { return nil }
        let stops = stops(key, model: model)
        return HallOfFameMomentNight(id: key, title: ev.title, day: ev.date, person: ev.person,
                                     stops: stops.map(\.name),
                                     neighborhood: OnThisDay.neighborhood(stops.map(\.area)))
    }

    /// The Hall of Fame share card's data for the night, as its own page makes it: the cover you
    /// chose leads, and each photo has its stop, so someone's place stays off the card. `shown` are
    /// the photos already on screen, for when the rest can't be read (offline).
    @MainActor
    static func card(_ nightId: String, model: AppModel, shown: [String] = []) async -> ShareCardData? {
        guard let key = key(nightId, in: model), let ev = model.db.evenings[key] else { return nil }
        await NightCoverStore.shared.load(nightIds: [key])
        let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: model.db, perStop: true, covers: true)
        return shareData(key, model: model, index: index, chosenCover: NightCoverStore.shared.chosen(for: key),
                         shown: shown)
    }

    static func shareData(_ nightId: String, model: AppModel, index: NightPhotoIndex, chosenCover: String?,
                          shown: [String] = []) -> ShareCardData? {
        guard let key = key(nightId, in: model) else { return nil }
        let photos = index.shareCardPhotosCoverFirst(nightId: key, stopIds: stops(key, model: model).map(\.id),
                                                     chosen: chosenCover)
        guard !photos.urls.isEmpty else { return shareData(key, model: model, photoURLs: shown) }
        return shareData(key, model: model, photoURLs: photos.urls, photoStops: photos.stops)?
            .sentAsItIs(coverChosen: NightCover.isChosen(chosenCover, in: index.refsByNight[key] ?? []))
    }

    private static func shareData(_ key: String, model: AppModel, photoURLs: [String],
                                  photoStops: [String: Int] = [:]) -> ShareCardData? {
        guard let ev = model.db.evenings[key] else { return nil }
        let stops = stops(key, model: model)
        return ShareCardData(
            title: ev.title, person: ev.person,
            score: NightRecapView.shareScore(key, model: model),
            dateLabel: formatShareCardDate(ev.date),
            venues: stops.map { (name: $0.name, category: $0.category, timeMinutes: $0.timeMinutes) },
            photoURLs: photoURLs, photoStops: photoStops,
            bandLabel: model.db.eveningBucket[key].map { band(for: $0).label },
            nightDate: ev.date,
            coverURL: photoURLs.first,
            hallOfFame: true,
            venuePlaces: stops.map(NightRecapView.skyPlace),
            area: OnThisDay.neighborhood(stops.filter { !PrivatePlace.isPrivate(subtype: $0.subtype) }.map(\.area))
        ).hidingPrivatePlaces(stops.map(\.subtype))
    }

    /// The night's photos (signed links), or none for a night that isn't on the server yet.
    static func photos(_ nightId: String) async -> [String] {
        guard isServerUUID(nightId) else { return [] }
        return (try? await SupabaseAPI.shared.fetchNightPhotos(nightId: nightId)) ?? []
    }
}

// MARK: - Presenting

struct OnThisDayOpen: Identifiable, Equatable {
    let id: String
}

extension View {
    /// The Jan 1 pack (once, on January 1, at a calm moment: `busy` false, Lore in front, past
    /// onboarding, your nights loaded), the "On this day" memory screen, and the push kept in step
    /// with your Hall of Fame.
    func hallOfFameMoments(model: AppModel, auth: AuthModel, busy: Bool) -> some View {
        modifier(HallOfFameMomentsModifier(model: model, auth: auth, busy: busy))
    }

    /// The pack, full screen, for `open`'s year: by itself on January 1 (RootView), or from Year in
    /// Review. Either way it counts as seen, and nothing else comes up over it.
    func janFirstPackCover(_ open: Binding<JanFirstPackPresenter.Open?>, model: AppModel, auth: AuthModel,
                           clock: Date? = nil) -> some View {
        fullScreenCover(item: open, onDismiss: { JanFirstPackPresenter.shared.onScreen = false }) { open in
            JanFirstPackView(year: open.year, model: model, auth: auth, clock: clock)
                .onAppear {
                    JanFirstPackPresenter.shared.onScreen = true
                    JanFirstPackPresenter.shared.markSeen(open.year, userId: SupabaseAPI.shared.userId)
                }
        }
    }
}

private struct HallOfFameMomentsModifier: ViewModifier {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    let busy: Bool
    @ObservedObject private var store = HallOfFameStore.shared
    @ObservedObject private var pack = JanFirstPackPresenter.shared
    @ObservedObject private var router = OnThisDayRouter.shared
    @Environment(\.scenePhase) private var scenePhase

    private var memory: Binding<OnThisDayOpen?> {
        Binding(get: { router.nightId.map(OnThisDayOpen.init) }, set: { router.nightId = $0?.id })
    }

    func body(content: Content) -> some View {
        content
            .task {
                await store.load()
                marksChanged()
            }
            .onChange(of: store.marks) { _, _ in marksChanged() }
            .onChange(of: model.serverLibraryApplied) { _, _ in marksChanged() }
            .onChange(of: busy) { _, nowBusy in if !nowBusy { presentPackIfDue() } }
            .onChange(of: scenePhase) { _, phase in if phase == .active { presentPackIfDue() } }
            .janFirstPackCover($pack.open, model: model, auth: auth)
            .sheet(item: memory) { open in
                OnThisDayMemoryView(nightId: open.id, model: model)
            }
    }

    /// Marks came in or changed: the push follows them, and the pack may be due.
    private func marksChanged() {
        if let nights = OnThisDayScheduler.knownNights(model: model) {
            Task { await OnThisDayScheduler.refresh(nights: nights) }
        }
        presentPackIfDue()
    }

    /// Puts the pack up when it's due (`JanFirstPack.autoOpenYear`) and nothing else is up. If
    /// SwiftUI couldn't present it, it lets go, so the next calm moment tries again; it only
    /// counts as seen once it's on screen.
    private func presentPackIfDue() {
        guard pack.open == nil, !pack.onScreen, !busy, scenePhase == .active, Onboarding.isDone,
              model.serverLibraryApplied,
              let year = JanFirstPack.autoOpenYear(now: Date(), calendar: .current, marks: store.currentMarks(),
                                                   seenYear: pack.seenYear(userId: SupabaseAPI.shared.userId))
        else { return }
        pack.open = JanFirstPackPresenter.Open(year: year)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !pack.onScreen { pack.open = nil }
        }
    }
}

// MARK: - The Jan 1 pack

/// The pack's inks: matte paper and the share card's ink (an image-like moment, like the card).
private enum PackInk {
    static let paper = CardInk.paper
    static let ink = CardInk.ink
    static let inkMuted = CardInk.ink.opacity(0.62)
    static let edge = CardInk.ink.opacity(0.12)
}

struct JanFirstPackView: View {
    let year: Int
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    /// The time it is, for the date line. Nil: now. Tests and screenshots hold it.
    var clock: Date? = nil
    @ObservedObject private var store = HallOfFameStore.shared
    @ObservedObject private var visibility = OwnNightVisibility.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var torn = false
    @State private var opened = false
    @State private var lifted: String?
    @State private var firstName: String?
    @State private var send: HallOfFameSendRequest?
    @State private var preparing = false

    private var nights: [HallOfFameMomentNight] {
        JanFirstPack.nights(store.marks, year: year).compactMap { HallOfFameMomentData.night($0.nightId, model: model) }
    }

    private var liftedNight: HallOfFameMomentNight? {
        lifted.flatMap { id in nights.first { $0.id == id } }
    }

    /// The card's night: the lifted one, else the first. Never one that is Only me.
    private var nightToShare: HallOfFameMomentNight? {
        if let liftedNight { return visibility.hidesSharing(liftedNight.id) ? nil : liftedNight }
        return nights.first { !visibility.hidesSharing($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.spaceLG) {
                JanFirstPackHeader(dateLine: JanFirstPack.dateLine(now: clock ?? Date(), calendar: .current), name: firstName)
                stage
                below
            }
            .padding(.horizontal, Theme.spaceXL)
            .padding(.vertical, Theme.spaceLG)
        }
        .background(Theme.background.ignoresSafeArea())
        .overlay(alignment: .topTrailing) { closeButton }
        .task { await loadName() }
        .hallOfFameSend($send)
    }

    private var stage: some View {
        ZStack {
            if !opened || !reduceMotion {
                JanFirstPackWrapper(year: year, torn: torn, reduceMotion: reduceMotion)
                    .opacity(reduceMotion && torn ? 0 : 1)
                    .allowsHitTesting(!torn)
                    .onTapGesture { openPack() }
                    .accessibilityHidden(torn)
            }
            JanFirstPackFan(nights: nights, opened: opened, reduceMotion: reduceMotion, lifted: $lifted)
        }
        .frame(height: 360)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var below: some View {
        if opened {
            JanFirstPackFooter(lifted: liftedNight, preparing: preparing,
                               onShare: nightToShare == nil ? nil : makeCard, onDone: { dismiss() })
                .transition(.opacity)
        } else {
            SlideToOpen(onOpen: openPack)
                .padding(.top, Theme.spaceSM)
        }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(Theme.body.weight(.semibold))
                .foregroundColor(Theme.textSecondary)
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(JanFirstPack.done)
        .padding(.trailing, Theme.spaceSM)
    }

    private func openPack() {
        guard !torn else { return }
        HallOfFameHaptics.marked()
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.35)) {
                torn = true
                opened = true
            }
        } else {
            withAnimation(.easeIn(duration: 0.32)) { torn = true }
            withAnimation(.spring(response: 0.62, dampingFraction: 0.74).delay(0.22)) { opened = true }
        }
        UIAccessibility.post(notification: .announcement, argument: JanFirstPack.keepTitle)
    }

    private func makeCard() {
        guard !preparing, let night = nightToShare else { return }
        preparing = true
        Task { @MainActor in
            if let data = await HallOfFameMomentData.card(night.id, model: model) {
                send = HallOfFameSendRequest(data: data)
            }
            preparing = false
        }
    }

    private func loadName() async {
        let username = auth.currentUsername
        firstName = JanFirstPack.firstName(displayName: nil, username: username)
        let display = (try? await SupabaseAPI.shared.fetchMyProfile())?.displayName
        if let name = JanFirstPack.firstName(displayName: display, username: username) { firstName = name }
    }
}

/// "Fri, Jan 1, 2027", "Happy new year" and your first name.
private struct JanFirstPackHeader: View {
    let dateLine: String
    let name: String?

    var body: some View {
        VStack(spacing: Theme.spaceXS) {
            Text(dateLine)
                .font(Facelift.Fonts.mono(13, relativeTo: .caption))
                .foregroundColor(Theme.textSecondary)
            Text(JanFirstPack.title)
                .font(Facelift.Fonts.serif(34, relativeTo: .largeTitle))
                .foregroundColor(Theme.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let name {
                Text(name)
                    .font(Facelift.Fonts.name(40, relativeTo: .largeTitle))
                    .foregroundColor(Theme.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.spaceXL)
        .accessibilityElement(children: .combine)
    }
}

/// The matte paper pack: a crimped strip on top that tears away, and the body with the wordmark,
/// the year, "Hall of Fame" and "Only the nights you marked." With Reduce Motion it just fades.
private struct JanFirstPackWrapper: View {
    let year: Int
    let torn: Bool
    let reduceMotion: Bool

    private var flies: Bool { torn && !reduceMotion }

    var body: some View {
        VStack(spacing: 0) {
            PackCrimp()
                .fill(PackInk.paper)
                .frame(width: 220, height: 22)
                .offset(x: flies ? 40 : 0, y: flies ? -140 : 0)
                .rotationEffect(.degrees(flies ? -14 : 0))
                .opacity(torn ? 0 : 1)
            JanFirstPackBody(year: year)
                .offset(y: flies ? 300 : 0)
                .opacity(torn ? 0 : 1)
        }
        .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(HallOfFame.title), \(year). \(JanFirstPack.packLine)")
    }
}

private struct JanFirstPackBody: View {
    let year: Int

    var body: some View {
        VStack(spacing: Theme.spaceSM) {
            // The wordmark's own drawing, in the pack's ink (`LoreWordmark` follows the theme).
            Image(LoreWordmark.imageName)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(height: 30)
                .foregroundStyle(PackInk.ink)
            Text(String(year))
                .font(Facelift.Fonts.wide(44, relativeTo: .largeTitle))
                .foregroundColor(PackInk.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            HallOfFameTitle(orbSize: 30, font: Facelift.Fonts.serif(20, relativeTo: .title3), color: PackInk.ink)
            Text(JanFirstPack.packLine)
                .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                .foregroundColor(PackInk.inkMuted)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        }
        .padding(Theme.spaceLG)
        .frame(width: 220, height: 290)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(PackInk.paper))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(PackInk.edge, lineWidth: 1))
    }
}

/// The pack's crimped top edge: a strip with a zigzag along its bottom. The New Year's Eve pack
/// (NewYearsPackViews.swift) has it too.
struct PackCrimp: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let teeth = 14
        let w = rect.width / CGFloat(teeth)
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - 5))
        for i in stride(from: teeth, to: 0, by: -1) {
            let x = rect.minX + CGFloat(i) * w
            p.addLine(to: CGPoint(x: x - w / 2, y: rect.maxY))
            p.addLine(to: CGPoint(x: x - w, y: rect.maxY - 5))
        }
        p.closeSubpath()
        return p
    }
}

/// The marked nights as cards, fanned out once the pack is open. Tapping one lifts it (again
/// puts it back). With Reduce Motion they fade in where they sit.
private struct JanFirstPackFan: View {
    let nights: [HallOfFameMomentNight]
    let opened: Bool
    let reduceMotion: Bool
    @Binding var lifted: String?

    private var spread: CGFloat {
        nights.count > 1 ? min(58, 210 / CGFloat(nights.count - 1)) : 0
    }

    var body: some View {
        ZStack {
            ForEach(Array(nights.enumerated()), id: \.element.id) { i, night in
                card(night, index: i)
            }
        }
        .allowsHitTesting(opened)
        .accessibilityHidden(!opened)
    }

    private func card(_ night: HallOfFameMomentNight, index i: Int) -> some View {
        let middle: CGFloat = CGFloat(nights.count - 1) / 2
        let step: CGFloat = CGFloat(i) - middle
        let isLifted: Bool = lifted == night.id
        // Before opening (with motion) the cards wait inside the pack, small and below; Reduce
        // Motion keeps them where they rest and only fades them in.
        let resting: Bool = opened || reduceMotion
        let angle: Double = (isLifted || !resting) ? 0 : Double(step) * 7
        let x: CGFloat = resting ? step * spread : 0
        let y: CGFloat = !resting ? 150 : (isLifted ? -36 : abs(step) * 10)
        let scale: CGFloat = isLifted ? 1.1 : (resting ? 1 : 0.6)
        let layer: Double = isLifted ? 100 : Double(i)
        return Button { lift(night.id) } label: {
            JanFirstPackCard(night: night, index: i)
        }
        .buttonStyle(.plain)
        .rotationEffect(.degrees(angle))
        .offset(x: x, y: y)
        .scaleEffect(scale)
        .opacity(opened ? 1 : 0)
        .zIndex(layer)
        .accessibilityLabel(accessibilityText(night))
        .accessibilityAddTraits(isLifted ? [.isButton, .isSelected] : .isButton)
    }

    private func lift(_ id: String) {
        let next = lifted == id ? nil : id
        if reduceMotion {
            withAnimation(.easeInOut(duration: 0.25)) { lifted = next }
        } else {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { lifted = next }
        }
        FaceliftHaptics.selection()
    }

    private func accessibilityText(_ night: HallOfFameMomentNight) -> String {
        [night.title, night.dayLine, night.withLine].compactMap { $0 }.joined(separator: ", ")
    }
}

/// One night on a matte card: its orb, title and date.
private struct JanFirstPackCard: View {
    let night: HallOfFameMomentNight
    let index: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            HStack {
                Spacer(minLength: 0)
                HallOfFameOrb(size: 40, phase: Double(index) * 0.55)
            }
            Spacer(minLength: 0)
            Text(night.title)
                .font(Facelift.Fonts.card(17, relativeTo: .headline))
                .foregroundColor(PackInk.ink)
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.leading)
            OnlyMeDated(nightId: night.id, font: .caption2, color: PackInk.inkMuted) {
                Text(ProfileShelf.shortDay(night.day) ?? formatDateLabel(night.day))
                    .font(Facelift.Fonts.mono(11, relativeTo: .caption2))
                    .foregroundColor(PackInk.inkMuted)
                    .lineLimit(1)
            }
        }
        .padding(Theme.spaceMD)
        .frame(width: 150, height: 210, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(HallOfFameInk.faceTone(night.id)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PackInk.edge, lineWidth: 1))
        .shadow(color: .black.opacity(0.14), radius: 8, y: 5)
    }
}

/// Under the open pack: "The nights you'll keep.", the hint or the lifted night's details, then
/// Make the share card and Done.
private struct JanFirstPackFooter: View {
    let lifted: HallOfFameMomentNight?
    let preparing: Bool
    /// Nil when there is no night to send: the ones here are Only me.
    let onShare: (() -> Void)?
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: Theme.spaceSM) {
            Text(JanFirstPack.keepTitle)
                .font(Facelift.Fonts.serif(22, relativeTo: .title3))
                .foregroundColor(Theme.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let lifted {
                JanFirstPackLiftedDetail(night: lifted)
            } else {
                Text(JanFirstPack.liftHint)
                    .font(Facelift.Fonts.mono(13, relativeTo: .caption))
                    .foregroundColor(Theme.textSecondary)
            }
            if let onShare {
                PrimaryButton(title: JanFirstPack.makeCard, disabled: preparing, busy: preparing, action: onShare)
                    .padding(.top, Theme.spaceSM)
            }
            TextLinkButton(title: JanFirstPack.done, action: onDone)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct JanFirstPackLiftedDetail: View {
    let night: HallOfFameMomentNight

    var body: some View {
        VStack(spacing: Theme.spaceXS) {
            Text(night.title)
                .font(Facelift.Fonts.card(20, relativeTo: .title3))
                .foregroundColor(Theme.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(night.dayLine)
                .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                .foregroundColor(Theme.textSecondary)
            if let with = night.withLine {
                Text(with)
                    .font(Theme.body)
                    .foregroundColor(Theme.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Slide to open": drag the knob along the track to open the pack; a tap opens it too. The
/// New Year's Eve pack opens the same way.
struct SlideToOpen: View {
    let onOpen: () -> Void
    @State private var drag: CGFloat = 0
    private let knob: CGFloat = 52

    var body: some View {
        GeometryReader { box in
            let travel = max(box.size.width - knob - 8, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(HallOfFameInk.fill)
                Text(JanFirstPack.slideToOpen)
                    .font(Facelift.Fonts.mono(14, relativeTo: .body))
                    .foregroundColor(Theme.textSecondary)
                    // One line inside the track, clear of the knob, at any text size.
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.horizontal, knob + 8)
                    .frame(maxWidth: .infinity)
                    .opacity(1 - Double(drag / travel))
                Circle()
                    .fill(Theme.text)
                    .overlay(Image(systemName: "chevron.right").font(Theme.body.weight(.bold)).foregroundColor(Theme.background))
                    .frame(width: knob, height: knob)
                    .padding(.leading, 4)
                    .offset(x: drag)
                    .gesture(slide(travel: travel))
            }
            .contentShape(Capsule())
            .onTapGesture { onOpen() }
        }
        .frame(height: knob + 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(JanFirstPack.slideToOpen)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen() }
    }

    private func slide(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in drag = min(max(0, value.translation.width), travel) }
            .onEnded { _ in
                if drag > travel * 0.7 {
                    drag = travel
                    onOpen()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { drag = 0 }
                }
            }
    }
}

/// Your pack at the top of its year in Year in Review, all January: a small paper pack, "Your 2026
/// pack" and Open it. At accessibility sizes the words go under the pack, at the card's full width.
struct YearPackCard: View {
    let year: Int
    /// This account has opened it on this phone.
    let seen: Bool
    let onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceMD))
            : AnyLayout(HStackLayout(spacing: Theme.spaceLG))
        Button(action: onOpen) {
            layout {
                smallPack
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    Text(JanFirstPack.cardTitle(year: year))
                        .font(Facelift.Fonts.serif(20, relativeTo: .title3)).foregroundColor(Theme.text)
                    Text(JanFirstPack.packLine)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    Text(JanFirstPack.cardAction(seen: seen))
                        .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface)
            .cornerRadius(16)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The button is already one element: ignoring its children as well would take its action away.
        .accessibilityLabel("\(JanFirstPack.cardTitle(year: year)). \(JanFirstPack.packLine) \(JanFirstPack.cardAction(seen: seen))")
        .accessibilityIdentifier("year.pack")
    }

    /// The pack itself, small: the same paper and crimped edge, with the orb on it.
    private var smallPack: some View {
        VStack(spacing: 0) {
            PackCrimp().fill(PackInk.paper).frame(width: 48, height: 9)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(PackInk.paper)
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).stroke(PackInk.edge, lineWidth: 1))
                .overlay(HallOfFameOrb(size: 26, breathes: false))
                .frame(width: 48, height: 58)
        }
        .rotationEffect(.degrees(-4))
        .shadow(color: .black.opacity(0.14), radius: 5, y: 3)
    }
}

// MARK: - "A year ago tonight"

/// What tapping "A year ago tonight" opens: a short memory of the night.
struct OnThisDayMemoryView: View {
    let nightId: String
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [String] = []
    @State private var send: HallOfFameSendRequest?
    @State private var preparing = false
    @State private var openNight = false
    @ObservedObject private var visibility = OwnNightVisibility.shared

    private var night: HallOfFameMomentNight? { HallOfFameMomentData.night(nightId, model: model) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    Text(OnThisDay.screenTitle)
                        .font(Facelift.Fonts.serif(30, relativeTo: .largeTitle))
                        .foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let night {
                        OnThisDayPhotoStack(photos: photos, nightId: night.id)
                        OnThisDayDetails(night: night)
                        actions(night)
                    }
                }
                .padding(.horizontal, Theme.spaceXL)
                .padding(.vertical, Theme.spaceLG)
            }
            .background(Theme.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.foregroundColor(Theme.text)
                }
            }
        }
        .signedPhotoReload(id: nightId) {
            let loaded = await HallOfFameMomentData.photos(night?.id ?? nightId)
            // A failed reload (offline) keeps the photos already showing.
            if !Task.isCancelled, !loaded.isEmpty { photos = loaded }
        }
        .hallOfFameSend($send)
        .sheet(isPresented: $openNight) {
            if let key = night?.id {
                NightRecapView(eveningId: key, model: model, isPresented: $openNight)
            }
        }
    }

    private func actions(_ night: HallOfFameMomentNight) -> some View {
        VStack(spacing: Theme.spaceSM) {
            if !visibility.hidesSharing(night.id) {
                PrimaryButton(title: HallOfFame.sendTitle(night.friends), disabled: preparing, busy: preparing) {
                    makeCard(night)
                }
            }
            TextLinkButton(title: OnThisDay.openNight) { openNight = true }
                .frame(maxWidth: .infinity)
        }
        .padding(.top, Theme.spaceSM)
    }

    private func makeCard(_ night: HallOfFameMomentNight) {
        guard !preparing else { return }
        preparing = true
        Task { @MainActor in
            if let data = await HallOfFameMomentData.card(night.id, model: model, shown: photos) {
                send = HallOfFameSendRequest(data: data)
            }
            preparing = false
        }
    }
}

/// The night's orb, date and neighborhood, name, route and who was there.
private struct OnThisDayDetails: View {
    let night: HallOfFameMomentNight

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack(spacing: Theme.spaceSM) {
                HallOfFameOrb(size: 40)
                OnlyMeDated(nightId: night.id) {
                    Text(OnThisDay.dateLine(day: night.day, neighborhood: night.neighborhood))
                        .font(Facelift.Fonts.mono(13, relativeTo: .caption))
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(night.title)
                .font(Facelift.Fonts.card(28, relativeTo: .title))
                .foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let route = OnThisDay.route(night.stops) {
                Text(route)
                    .font(Theme.body)
                    .foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let with = night.withLine {
                Text(with)
                    .font(Theme.body.weight(.semibold))
                    .foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Up to four of the night's photos in a small stack, a little askew. A tap sends the top one to
/// the back. With Reduce Motion it cross-fades; with no photos, a matte card holds the orb.
private struct OnThisDayPhotoStack: View {
    let photos: [String]
    let nightId: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var front = 0
    private static let tilts: [Double] = [-3, 4, -6, 2]

    private var shown: [String] { Array(photos.prefix(4)) }

    var body: some View {
        ZStack {
            if shown.isEmpty {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(HallOfFameInk.faceTone(nightId))
                    .overlay(HallOfFameOrb(size: 72))
            } else {
                ForEach(Array(shown.enumerated()), id: \.offset) { i, url in
                    photo(url, depth: depth(of: i))
                }
            }
        }
        .frame(height: 300)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { flip() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown.isEmpty ? HallOfFame.title : "Photo \(front % shown.count + 1) of \(shown.count)")
        .accessibilityHint(shown.count > 1 ? OnThisDay.photosHint : "")
        .accessibilityAddTraits(.isImage)
        .accessibilityAction { flip() }
    }

    /// 0 for the photo on top, then each one further back.
    private func depth(of index: Int) -> Int {
        // `front` can be past the end after a reload that brought fewer photos.
        let n = max(shown.count, 1)
        return ((index - front) % n + n) % n
    }

    private func photo(_ url: String, depth: Int) -> some View {
        let angle: Double = reduceMotion ? 0 : Self.tilts[depth % Self.tilts.count]
        let x: CGFloat = reduceMotion ? 0 : CGFloat(depth) * 8
        let y: CGFloat = reduceMotion ? 0 : CGFloat(depth) * -6
        let shownOpacity: Double = (reduceMotion && depth > 0) ? 0 : 1
        return ProfilePhoto(url: url)
            .frame(width: 230, height: 290)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(CardInk.paper, lineWidth: 4))
            .shadow(color: .black.opacity(0.16), radius: 8, y: 4)
            .rotationEffect(.degrees(angle))
            .offset(x: x, y: y)
            .opacity(shownOpacity)
            .zIndex(Double(shown.count - depth))
    }

    private func flip() {
        guard shown.count > 1 else { return }
        let animation: Animation = reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.42, dampingFraction: 0.78)
        withAnimation(animation) { front = (front + 1) % shown.count }
    }
}
