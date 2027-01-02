import CoreImage
import SwiftUI
import UIKit
import LoreCore

// The invite to a night people can join, for whoever made it and whoever opens its link: the sky, who's
// in, and "I'm in". Joining is never being on the night: whoever made the plan says who came when they
// log it. What each person may see is the server's `plan_invite`.

/// One of Your plans, opened from Explore: what the phone knows at once, then the server's.
struct PlanInviteSheet: View {
    let open: WeekOpenPlan
    let onClose: () -> Void
    @ObservedObject private var plans = WeekPlans.shared

    private var known: PlanInvite? {
        switch open {
        case .sent(let id):
            return plans.sent.first { $0.id == id }.map {
                PlanInvite(id: $0.id, token: $0.shareToken, title: $0.title, startsAt: $0.startsAt, expiresAt: $0.expiresAt,
                           stops: $0.places, isMine: true, people: $0.joiners.compactMap(\.friend))
            }
        case .joined(let id):
            return plans.joined.first { $0.id == id }.map {
                PlanInvite(id: $0.id, title: $0.title, startsAt: $0.startsAt, expiresAt: $0.expiresAt,
                           stops: $0.stops.map { InviteStop(name: $0) }, ownerName: $0.ownerName, isIn: true)
            }
        }
    }

    var body: some View {
        Group {
            if let known {
                PlanInviteView(invite: known, token: known.token, refreshes: true, onClose: onClose)
            } else {
                Color.clear.onAppear(perform: onClose)
            }
        }
        .presentationCornerRadius(34)
    }
}

struct PlanInviteView: View {
    @State var invite: PlanInvite
    /// The code in the link it was opened from, or your own plan's.
    let token: String?
    /// Reads it again as it opens (Your plans).
    var refreshes = false
    let onClose: () -> Void
    var now: () -> Date = Date.init
    var calendar: Calendar = .current

    @ObservedObject private var plans = WeekPlans.shared
    @State private var working = false
    @State private var problem: String?
    @State private var asksToCancel = false
    @State private var changing = false
    @State private var sheet: Sheet?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Sheet: Identifiable {
        case people, code, share(String)
        var id: String {
            switch self {
            case .people: return "people"
            case .code: return "code"
            case .share: return "share"
            }
        }
    }

    private var me: SBFriend? {
        SupabaseAPI.shared.userId.map { SBFriend(id: $0, username: "you", displayName: nil, avatarUrl: nil) }
    }

    /// On your own plan, whoever Your plans has: taking someone off shows there at once.
    private var people: [SBFriend] {
        guard invite.isMine, let mine = plans.sent.first(where: { $0.id == invite.id }) else { return invite.people }
        return mine.joiners.compactMap(\.friend)
    }

    private var shown: PlanInvite {
        var i = invite
        i.people = people
        return i
    }

    var body: some View {
        // Now and next move with the clock.
        TimelineView(.everyMinute) { _ in page(PlanMoment.at(now(), startsAt: invite.startsAt, stops: invite.stops)) }
            .background(Self.ground.ignoresSafeArea())
            .environment(\.colorScheme, .dark)
            .overlay(alignment: .top) { bar }
            .task { if refreshes { await reload() } }
            .sheet(item: $sheet) { which in
                switch which {
                case .people: PlanPeopleSheet(invite: shown, problem: problem, onRemove: invite.isMine ? remove : nil)
                case .code: if let link = invite.link { PlanCodeSheet(title: invite.title, link: link) }
                case .share(let text): ShareSheet(items: [text])
                }
            }
            .fullScreenCover(isPresented: $changing) {
                PlanMakerView(draft: PlanDraft(changing: invite, now: now()), changing: invite.id,
                              onChanged: { saved in Task { @MainActor in await reload(orElse: saved) } }, onClose: { changing = false })
            }
            .confirmationDialog(PlanCopy.cancelTitle, isPresented: $asksToCancel, titleVisibility: .visible) {
                Button(PlanCopy.cancelPlan, role: .destructive) { cancel() }
                Button(PlanCopy.keepPlan, role: .cancel) {}
            } message: {
                Text(PlanCopy.cancelMessage)
            }
    }

    static let ground = Color(red: 0x0E / 255, green: 0x07 / 255, blue: 0x16 / 255)

    // MARK: The page

    private func page(_ moment: PlanMoment) -> some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    PlanSkyView(look: invite.look, stops: invite.stops, lit: shown.litCount, moment: moment, calendar: calendar)
                        .frame(height: max(340, geo.size.height * 0.60))
                        .overlay(alignment: .bottom) {
                            LinearGradient(colors: [.clear, Self.ground], startPoint: .top, endPoint: .bottom).frame(height: 90)
                        }
                    words(moment)
                        .padding(.horizontal, 28).padding(.bottom, 24)
                        .frame(minHeight: geo.size.height * 0.40, alignment: .bottom)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .ignoresSafeArea(edges: .top)
    }

    private func words(_ moment: PlanMoment) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let host = invite.host {
                Text(PlanInviteCopy.hosted(host)).font(WeekType.mono(14, medium: true)).foregroundColor(Color(red: 0.16, green: 0.07, blue: 0.05))
                    .padding(.horizontal, 13).padding(.vertical, 6)
                    .background(Color(red: 0xFB / 255, green: 0xC8 / 255, blue: 0x93 / 255), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                Text(PlanInviteCopy.kicker(invite)).font(WeekType.mono(14)).foregroundColor(Color(red: 0.96, green: 0.87, blue: 0.89))
            }
            Text(invite.title)
                .font(WeekType.serif(44, .largeTitle)).tracking(-0.8).foregroundColor(WeekDark.text)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            if let startsAt = invite.startsAt {
                Text(PlanInviteCopy.when(startsAt, calendar: calendar)).font(WeekType.mono(16)).foregroundColor(.white)
                    .accessibilityLabel(PlanTime.day(startsAt, calendar) + ", " + PlanTime.label(startsAt, calendar))
                    .padding(.top, 12)
            }
            if let line = PlanInviteCopy.moment(moment, stops: invite.stops, calendar: calendar) {
                Text(line).scaledFont(size: 15, weight: .semibold).foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
            if typeSize.isAccessibilitySize { PlanStopList(stops: invite.stops, ink: .white).padding(.top, 14) }
            // Behind LaunchFlags.reservationOnPlans, off in every build: the strip draws nothing and reads nothing
            // while it is off (universe/reservations). On, it is the plan's table, for everyone on the plan.
            ReservationPlanStrip(plan: invite, now: now, calendar: calendar,
                                 onPlanChanged: { saved in Task { @MainActor in await reload(orElse: saved) } })
            whosIn.padding(.top, 18)
            if let problem {
                Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 14)
            }
            answer.padding(.top, 18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var whosIn: some View {
        if let line = PlanInviteCopy.whosIn(people, me: SupabaseAPI.shared.userId) {
            Button { FaceliftHaptics.play(.open); problem = nil; sheet = .people } label: {
                HStack(spacing: 13) {
                    HStack(spacing: -11) {
                        ForEach(Array(people.prefix(4).enumerated()), id: \.element.id) { i, p in
                            MatteFace(id: p.id, name: whoName(of: p), photoURL: p.avatarUrl.flatMap { URL(string: $0) }, size: 36, ring: false)
                                .background { Circle().fill(Self.ground).padding(-2) }
                                .zIndex(Double(4 - i))
                        }
                    }
                    .accessibilityHidden(true)
                    Text(line).scaledFont(size: 15.5).foregroundColor(WeekDark.text)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(WeekPressStyle(scale: 0.98))
            .accessibilityHint("Shows who's in")
        } else if invite.isMine {
            quiet(invite.host == nil ? PlanInviteCopy.nobodyYet : PlanInviteCopy.hostedStaysPrivate)
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text).scaledFont(size: 13.5).foregroundColor(WeekDark.kicker)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: The answer

    @ViewBuilder private var answer: some View {
        if invite.isOver(now: now()) {
            quiet(PlanInviteCopy.over)
        } else if invite.isMine {
            WeekCTA(title: PlanInviteCopy.send) {
                FaceliftHaptics.play(.open)
                sheet = invite.shareText(calendar: calendar).map { .share($0) }
            }
            .accessibilityIdentifier("plan.sendAgain")
        } else {
            VStack(spacing: 0) {
                if invite.isIn {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkle").accessibilityHidden(true)
                        Text(PlanInviteCopy.youreIn)
                    }
                    .scaledFont(size: 16, weight: .bold).foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                    .accessibilityElement(children: .combine)
                } else if invite.isOpen && token != nil {
                    WeekCTA(title: PlanInviteCopy.imIn, action: sayYes).accessibilityIdentifier("plan.in")
                }
                Button(action: sayNo) {
                    Text(PlanInviteCopy.cantMakeIt).scaledFont(size: 15.5).foregroundColor(WeekDark.body)
                        .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(WeekPressStyle(scale: 0.98))
                .accessibilityIdentifier("plan.out")
                quiet(PlanInviteCopy.whoSees(invite)).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
            .disabled(working).opacity(working ? 0.7 : 1)
        }
    }

    // MARK: The top

    private var bar: some View {
        HStack {
            Button(action: onClose) { PlanSkyButton(systemImage: "xmark") }
                .buttonStyle(WeekPressStyle(scale: 0.92)).accessibilityLabel("Close")
            Spacer()
            if hasMenu {
                Menu {
                    if invite.isMine && !invite.isOver(now: now()) {
                        Button { changing = true } label: { Label(PlanInviteCopy.change, systemImage: "pencil") }
                        if invite.link != nil {
                            Button { sheet = .code } label: { Label(PlanInviteCopy.code, systemImage: "qrcode") }
                        }
                    }
                    if let route { Button { PlanMaps.open(route) } label: { Label("Open in Apple Maps", systemImage: "map") } }
                    if invite.isMine {
                        Button(role: .destructive) { asksToCancel = true } label: { Label(PlanCopy.cancelPlan, systemImage: "trash") }
                    }
                } label: { PlanSkyButton(systemImage: "ellipsis") }
                .accessibilityLabel("More")
                .accessibilityIdentifier("plan.more")
            }
        }
        .padding(.horizontal, 16).padding(.top, 14)
    }

    private var hasMenu: Bool { invite.isMine || route != nil }

    /// Its stops for Apple Maps, when one has a spot.
    private var route: NightPlan? {
        let places = invite.stops.filter { $0.latitude != nil && $0.longitude != nil }
            .map { WeekPlace(name: $0.name, area: $0.area, latitude: $0.latitude, longitude: $0.longitude) }
        return places.first.map { NightPlan(start: $0, next: Array(places.dropFirst())) }
    }

    // MARK: Changes

    @MainActor private func reload(orElse saved: PlanInvite? = nil) async {
        if let fresh = try? await plans.invite(planId: invite.id) {
            withAnimation(Facelift.Motion.resolved(Facelift.Motion.crossfade, reduceMotion: reduceMotion)) { invite = fresh }
        } else if var saved {
            saved.people = invite.people
            invite = saved
        }
    }

    private func sayYes() {
        guard let token, !working else { return }
        FaceliftHaptics.answer()
        let before = invite
        problem = nil
        working = true
        invite = invite.answered(isIn: true, me: me)
        Task { @MainActor in
            let line = await plans.join(token: token)
            working = false
            if let line {
                invite = before
                show(line)
            } else {
                UIAccessibility.post(notification: .announcement, argument: PlanInviteCopy.youreIn)
                await reload()
            }
        }
    }

    private func sayNo() {
        guard invite.isIn else { onClose(); return }
        guard !working else { return }
        FaceliftHaptics.answer(adds: false)
        problem = nil
        working = true
        Task { @MainActor in
            let line = await plans.leave(planId: invite.id)
            working = false
            if let line { show(line) } else { onClose() }
        }
    }

    private func remove(_ friend: SBFriend) {
        FaceliftHaptics.answer(adds: false)
        problem = nil
        Task { @MainActor in
            if let line = await plans.remove(PlanJoiner(userId: friend.id, friend: friend), from: invite.id) {
                show(line)
            } else {
                // Who it shows when Your plans hasn't loaded.
                invite.people.removeAll { $0.id == friend.id }
            }
        }
    }

    private func cancel() {
        guard !working else { return }
        working = true
        Task { @MainActor in
            let line = await plans.cancel(planId: invite.id)
            working = false
            if let line { show(line) } else { onClose() }
        }
    }

    private func show(_ line: String) {
        FaceliftHaptics.error()
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion)) { problem = line }
        UIAccessibility.post(notification: .announcement, argument: line)
    }
}

/// Who's in, by name and face. On your own plan each can be taken off.
struct PlanPeopleSheet: View {
    let invite: PlanInvite
    /// Why someone couldn't be taken off. Here: the page's own line is behind this sheet.
    var problem: String? = nil
    let onRemove: ((SBFriend) -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(PlanInviteCopy.whosIn).font(WeekType.serif(28, .title)).foregroundColor(Facelift.Colors.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 12)
                let row = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                ForEach(invite.people) { p in
                    row {
                        MatteFace(id: p.id, name: whoName(of: p), photoURL: p.avatarUrl.flatMap { URL(string: $0) }, size: 40, ring: false)
                            .accessibilityHidden(true)
                        Text(whoName(of: p)).scaledFont(size: 16, weight: .semibold).foregroundColor(Facelift.Colors.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let onRemove {
                            WeekPill(title: PlanCopy.remove) { onRemove(p) }.accessibilityLabel(PlanCopy.removeLabel(whoName(of: p)))
                        }
                    }
                    .padding(.vertical, 8)
                }
                if let problem {
                    Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(Facelift.Colors.text)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                }
                if onRemove != nil && !invite.people.isEmpty {
                    Text(invite.linkJoins ? PlanInviteCopy.removeFine : PlanCopy.removeFine)
                        .scaledFont(size: 13).foregroundColor(Facelift.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                }
            }
            .padding(.horizontal, 24).padding(.top, 30).padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(Facelift.Colors.background)
    }
}

/// The link as a code, to hold up or print at a stop. It's the same link, drawn on the phone.
struct PlanCodeSheet: View {
    let title: String
    let link: PlanLink

    static func code(_ text: String) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let image = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let drawn = CIContext().createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: drawn)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text(title).font(WeekType.serif(28, .title)).foregroundColor(Facelift.Colors.text)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let code = Self.code(link.urlString) {
                    Image(uiImage: code).interpolation(.none).resizable().scaledToFit()
                        .frame(width: 230, height: 230).padding(18)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .accessibilityLabel(PlanInviteCopy.codeTitle)
                }
                Text(PlanInviteCopy.codeTitle).scaledFont(size: 16, weight: .semibold).foregroundColor(Facelift.Colors.text)
                Text(PlanInviteCopy.codeLine).scaledFont(size: 14).foregroundColor(Facelift.Colors.textSecondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24).padding(.top, 32).padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(Facelift.Colors.background)
    }
}

// MARK: - Screenshots

#if DEBUG
/// `plan-…` screens: made-up plans, no session, no network. New York, Dec 30 2026.
struct PlanShot: View {
    static let names = ["plan-row", "plan-make-empty", "plan-make", "plan-start", "plan-stop", "plan-invite", "plan-in", "plan-now",
                        "plan-owner", "plan-people", "plan-people-failed", "plan-hosted", "plan-code", "plan-log-card"]
    static let screens = names + names.map { $0 + "-dark" }

    let name: String

    private static let ny = WeekShots.ny
    private static func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { WeekShots.at(12, day, hour, minute) }
    private static func friend(_ name: String) -> SBFriend { SBFriend(id: name, username: name.lowercased(), displayName: name, avatarUrl: nil) }
    private static let people = ["Sam", "Ava", "Jo", "Leo"].map(friend)
    private static let link = PlanLink(token: String(repeating: "0a", count: 16))

    private static var crawl: PlanDraft {
        var d = PlanDraft(startsAt: at(30, 20))
        for n in ["Bar Pisellino", "Dante", "Smalls"] { d.add(InviteStop(name: n, latitude: 40.73, longitude: -74, category: .drinks)) }
        d.name = "One before New Year's"
        return d
    }

    private static func invite(mine: Bool = false, isIn: Bool = false) -> PlanInvite {
        PlanInvite(id: "shot", token: mine ? link?.token : nil, title: "One before New Year's", startsAt: at(30, 20),
                   stops: crawl.stops.map(\.place), look: .dusk, ownerName: "Noah", isMine: mine, isIn: isIn, stars: isIn ? 5 : 4,
                   people: people)
    }

    private static var hosted: PlanInvite {
        PlanInvite(id: "hosted", title: "Vinyl Thursday", startsAt: WeekShots.at(1, 14, 20, 0, year: 2027),
                   stops: [InviteStop(name: "Juniper Room", at: WeekShots.at(1, 14, 20, 0, year: 2027))], look: .ember,
                   host: "Juniper Room", ownerName: "Lore", stars: 11, people: Array(people.prefix(2)))
    }

    var body: some View {
        content
            .environment(\.colorScheme, name.hasSuffix("-dark") ? .dark : .light)
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
    }

    private func shown(_ invite: PlanInvite, now: Date = at(28, 21)) -> some View {
        PlanInviteView(invite: invite, token: Self.link?.token, onClose: {}, now: { now }, calendar: Self.ny)
    }

    @ViewBuilder private var content: some View {
        switch name.replacingOccurrences(of: "-dark", with: "") {
        case "plan-row":
            ScrollView {
                WeekPlansSection(sent: [SentPlan(id: "s", ownerId: "me", title: "One before New Year's", startsAt: Self.at(30, 20),
                                                 expiresAt: Self.at(31, 20), stops: ["Dante"],
                                                 joiners: Self.people.prefix(2).map { PlanJoiner(userId: $0.id, friend: $0) })],
                                 joined: [], canMake: true, onOpen: { _ in })
            }
            .background(Facelift.Colors.background)
        case "plan-make-empty": PlanMakerView(draft: PlanDraft(startsAt: Self.at(30, 20)), onClose: {})
        case "plan-make": PlanMakerView(draft: Self.crawl, onClose: {})
        case "plan-start": PlanStartSheet(startsAt: Date().addingTimeInterval(2 * 86_400), onPick: { _ in }, onDone: {}).background(LN.card)
        case "plan-stop":
            if let stop = Self.crawl.stops.dropFirst().first {
                PlanStopTimeSheet(stop: stop, onTime: { _ in }, onRemove: {}, onDone: {}).background(LN.card)
            }
        case "plan-in": shown(Self.invite(isIn: true))
        case "plan-now": shown(Self.invite(isIn: true), now: Self.at(30, 21, 40))
        case "plan-owner": shown(Self.invite(mine: true))
        case "plan-people": PlanPeopleSheet(invite: Self.invite(mine: true), onRemove: { _ in }).background(Facelift.Colors.background)
        case "plan-people-failed":
            PlanPeopleSheet(invite: Self.invite(mine: true), problem: PlanCopy.removeFailed, onRemove: { _ in })
                .background(Facelift.Colors.background)
        case "plan-hosted": shown(Self.hosted)
        case "plan-code":
            if let link = Self.link { PlanCodeSheet(title: "WV Holiday Bar Crawl", link: link).background(Facelift.Colors.background) }
        case "plan-log-card":
            LogNightCardView(card: .lastNight("2026-12-30"), onLog: {}, onClose: {}, planName: "One before New Year's")
                .padding(16).frame(maxHeight: .infinity, alignment: .top).background(Facelift.Colors.background)
        default: shown(Self.invite())
        }
    }
}
#endif
