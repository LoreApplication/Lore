import SwiftUI
import UIKit
import Contacts
import ContactsUI
import UserNotifications
import LoreCore

// MARK: - First run, steps 4 to 6 of 6: your people, your places, the morning after
//
// The approved mockup: onboarding-perms (Dec 19 2026), drawn on a 393 x 852 phone. This file
// draws it at the mockup's own coordinates, sizes, colors and timings on that canvas, scaled to
// fit other phones. The decisions are LoreCore's (`PermissionStepsFlow`, `GoToPick`,
// `FoundOnLore`, `ContactHashRequest`); the copy is `PermissionStepsCopy`.
// The living backdrop behind it is pluggable (OnboardingBackdrop.swift).

// MARK: - The mockup's tokens

enum PermStyle {
    static func hexColor(_ v: UInt32, _ alpha: Double = 1) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
              blue: Double(v & 0xFF) / 255, opacity: alpha)
    }

    // Plain light/dark pairs (the mockup's :root and .light variables).
    static let bg = pair(0xFFFFFF, 0x141312)
    static let text = pair(0x1A1614, 0xF3EEE6)
    static let text2 = pair(0x6B635C, 0x9E968E)
    static let line = pair(0xE4E0DC, 0x2D2A27)
    static let fill = pair(0xEEEBE7, 0x2B2826)
    static let card = pair(0xF6F4F1, 0x1F1D1B)
    static let ring = pair(0xFFFFFF, 0x141312)
    static let glassline = pair(0x000000, 0xFFFFFF, lightAlpha: 0.08, darkAlpha: 0.10)
    /// The check on Following and All followed: g1 in dark, a deeper pink in light.
    static let check = pair(0xB2416F, 0xF9A8C9)
    static let ink = hexColor(0x1A1614)
    static let g1 = hexColor(0xF9A8C9)

    static func pair(_ light: UInt32, _ dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let v = isDark ? dark : light
            return UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                           blue: CGFloat(v & 0xFF) / 255, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }

    /// CSS `linear-gradient(120deg, ...)` across a box.
    static let start120 = UnitPoint(x: 0.07, y: 0.25)
    static let end120 = UnitPoint(x: 0.93, y: 0.75)

    /// --g: the gradient on buttons, pins and rings.
    static let gradient = LinearGradient(stops: [
        .init(color: hexColor(0xF9A8C9), location: 0), .init(color: hexColor(0xFFCBA4), location: 0.52),
        .init(color: hexColor(0xCDB4F6), location: 1),
    ], startPoint: start120, endPoint: end120)

    /// The headline's italic words: --g in dark; in light, with the backdrop on, the mockup's
    /// deeper gradient so every letter keeps 4.5:1.
    static func headlineGradient(_ scheme: ColorScheme) -> LinearGradient {
        guard scheme == .light else { return gradient }
        return LinearGradient(stops: [
            .init(color: hexColor(0xB83F73), location: 0), .init(color: hexColor(0xB0541E), location: 0.52),
            .init(color: hexColor(0x7444C0), location: 1),
        ], startPoint: start120, endPoint: end120)
    }

    // Type. Gelasio, DM Mono and Inter aren't in the app yet (#350 brings them); the nearest
    // system faces stand in, at the mockup's sizes.
    static func serif(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .serif) }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }

    /// The mockup's face colors (MATTE).
    static let mattes: [UInt32] = [0xC27C93, 0xC4835E, 0x6F977D, 0x8E7DB6, 0xBB9553, 0xBC7272,
                                   0x5F9095, 0x8DA05E, 0x7C85B8, 0x6B82A8, 0xB9779C]
    static func matte(for key: String) -> Color {
        let sum = key.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
        return hexColor(mattes[sum % mattes.count])
    }

    /// The canvas the mockup is drawn on.
    static let canvas = CGSize(width: 393, height: 852)
    static let spring = Animation.timingCurve(0.3, 1.3, 0.5, 1, duration: 0.4)
    static let out = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.38)
}

// MARK: - Pieces

/// The mockup's 393 x 852 canvas, scaled to fit the phone and centered. Everything on it is
/// placed at the mockup's own coordinates.
struct PermCanvas<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geo in
            let w = PermStyle.canvas.width, h = PermStyle.canvas.height
            let s = min(geo.size.width / w, geo.size.height / h)
            ZStack(alignment: .topLeading) { content() }
                .frame(width: w, height: h, alignment: .topLeading)
                .scaleEffect(s, anchor: .topLeading)
                .offset(x: (geo.size.width - w * s) / 2, y: (geo.size.height - h * s) / 2)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Places a view with its top-left corner at (x, y) on the canvas.
    func permAt(_ x: CGFloat, _ y: CGFloat) -> some View { offset(x: x, y: y) }
}

/// A face: a matte disc with an initial (the mockup's .fc).
struct PermFace: View {
    enum Look { case plain, center, inner, picked, ghost }
    let initial: String
    var color: Color = PermStyle.hexColor(0x8A817A)
    var size: CGFloat = 44
    var look: Look = .plain
    /// A symbol instead of the initial ("Someone else").
    var symbol: String? = nil

    var body: some View {
        ZStack {
            if look == .ghost {
                Circle().fill(PermStyle.bg)
                Circle().strokeBorder(PermStyle.text2, style: StrokeStyle(lineWidth: 1.5, dash: [3.5, 3]))
            } else {
                Circle().fill(color)
                Circle().fill(LinearGradient(colors: [.white.opacity(0.09), .black.opacity(0.08)],
                                             startPoint: .top, endPoint: .bottom))
                Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            }
            if let symbol {
                Image(systemName: symbol).font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundColor(PermStyle.text2)
            } else {
                Text(initial)
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .tracking(-0.02 * size * 0.38)
                    .foregroundColor(look == .ghost ? PermStyle.text2 : PermStyle.hexColor(0xFFF8F1))
            }
        }
        .frame(width: size, height: size)
        .background {
            if look != .ghost {
                // The ring of background around every face (box-shadow 0 0 0 1.5px var(--ring)).
                Circle().fill(PermStyle.ring).padding(look == .center ? -2.5 : -1.5)
                    .shadow(color: .black.opacity(look == .center ? 0.42 : 0.28),
                            radius: look == .center ? 13 : 6, y: look == .center ? 10 : 4)
            }
        }
        .overlay {
            switch look {
            case .center: Circle().strokeBorder(PermStyle.gradient, lineWidth: 2.5).padding(-6)
            case .inner: Circle().strokeBorder(PermStyle.gradient, lineWidth: 2).padding(-4.5)
            case .picked: Circle().strokeBorder(PermStyle.gradient, lineWidth: 2.5).padding(-5)
            default: EmptyView()
            }
        }
        .accessibilityHidden(true)
    }
}

/// The big gradient button (.cta), and its plain and waiting looks.
struct PermCTA: View {
    enum Look { case gradient, disabled }
    let title: String
    var look: Look = .gradient
    var identifier = "perm.cta"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(PermStyle.sans(18, .bold))
                .foregroundColor(look == .gradient ? PermStyle.ink : PermStyle.text2)
                .frame(width: 345, height: 58)
                .background {
                    if look == .gradient {
                        Capsule().fill(PermStyle.gradient)
                            .overlay(Capsule().stroke(Color.white.opacity(0.5), lineWidth: 1)
                                .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.08))))
                            .shadow(color: PermStyle.g1.opacity(0.26), radius: 14, y: 10)
                    } else {
                        Capsule().fill(PermStyle.fill)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PermPress(scale: 0.97))
        .accessibilityIdentifier(identifier)
    }
}

/// "Not now" and "Skip for now" (.later).
struct PermLater: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(PermStyle.sans(15, .semibold)).foregroundColor(PermStyle.text2)
                .frame(width: 345, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PermPress(scale: 1))
        .accessibilityIdentifier("perm.notNow")
    }
}

/// A press: a quick squeeze; Reduce Motion dims instead of moving.
struct PermPress: ButtonStyle {
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(configuration.isPressed && reduceMotion && scale < 1 ? 0.7 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Follow, Following, Send, Sent, Add more (.pill).
struct PermPill: View {
    enum Look { case plain, on, gradient }
    let title: String
    var look: Look = .plain
    var minWidth: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if look == .on {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .heavy)).foregroundColor(PermStyle.check)
                }
                Text(title).font(PermStyle.sans(14, .bold))
            }
            .foregroundColor(look == .gradient ? PermStyle.ink : PermStyle.text)
            .padding(.horizontal, 16)
            .frame(minWidth: minWidth, minHeight: 44)
            .background {
                switch look {
                case .plain: Capsule().fill(PermStyle.fill)
                case .gradient: Capsule().fill(PermStyle.gradient)
                case .on: Capsule().strokeBorder(PermStyle.line, lineWidth: 1.5)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PermPress(scale: 0.95))
    }
}

/// The two-line headline (.ttl): serif 33/39, the last words in italic gradient.
struct PermTitle: View {
    let plain: String
    var emphasis: String? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let first = Text(plain).foregroundColor(PermStyle.text)
        let text: Text = emphasis.map {
            first + Text($0).italic().foregroundStyle(PermStyle.headlineGradient(scheme))
        } ?? first
        text
            .font(PermStyle.serif(33))
            .tracking(-0.5)
            .lineSpacing(39 - 33 * 1.2)
            .frame(width: 345, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .backdropScrim()
            .accessibilityAddTraits(.isHeader)
    }
}

/// The mono line under the headline (.sub).
struct PermSub: View {
    let text: String
    var body: some View {
        Text(text).font(PermStyle.mono(13)).lineSpacing(20 - 13 * 1.2).foregroundColor(PermStyle.text2)
            .frame(width: 345, alignment: .leading).backdropScrim()
    }
}

/// An icon, then a line with its bold part (.trust).
struct PermTrust: View {
    let symbol: String
    var iconSize: CGFloat = 18
    let lead: String
    var bold: String? = nil
    var tail: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: iconSize * 0.8, weight: .semibold))
                .foregroundColor(PermStyle.text).frame(width: iconSize, height: iconSize).padding(.top, 1)
                .accessibilityHidden(true)
            (Text(lead).foregroundColor(PermStyle.text2)
             + Text(bold.map { " " + $0 } ?? "").fontWeight(.semibold).foregroundColor(PermStyle.text)
             + Text(tail.map { " " + $0 } ?? "").foregroundColor(PermStyle.text2))
                .font(PermStyle.sans(13)).lineSpacing(19 - 13 * 1.2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 345, alignment: .leading)
        .backdropScrim()
        .accessibilityElement(children: .combine)
    }
}

/// The privacy policy, under the contacts privacy line.
private struct PermPrivacyLink: View {
    let font: Font

    var body: some View {
        // A Link, not link text: the whole 44 pt row takes the tap, not just the letters.
        Link(destination: SettingsInfo.privacyPolicyURL) {
            Text("Privacy Policy")
                .font(font)
                .foregroundColor(Theme.accent)
                .backdropScrim()
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
    }
}

/// Two rows with a round icon (.bul).
struct PermBullets: View {
    let rows: [(symbol: String, title: String, detail: String)]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(rows.indices, id: \.self) { i in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: rows[i].symbol).font(.system(size: 15, weight: .semibold))
                        .foregroundColor(PermStyle.text)
                        .frame(width: 36, height: 36).background(Circle().fill(PermStyle.fill))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(rows[i].title).font(PermStyle.sans(15, .semibold)).foregroundColor(PermStyle.text)
                        Text(rows[i].detail).font(PermStyle.sans(14)).foregroundColor(PermStyle.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .lineSpacing(19 - 14 * 1.2)
                    .padding(.top, 1)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(width: 345, alignment: .leading)
        .backdropScrim()
    }
}

/// The page glow behind the top of every step (#aura).
struct PermAura: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Ellipse().fill(PermStyle.gradient)
            .frame(width: 560, height: 460)
            .blur(radius: 70)
            .opacity(scheme == .dark ? 0.14 : 0.2)
            .permAt(-80, -190)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The six progress dots.
struct PermDots: View {
    let step: PermissionStep
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 7) {
            ForEach(1...PermissionStep.totalSteps, id: \.self) { i in
                Capsule()
                    .fill(i == step.rawValue ? AnyShapeStyle(PermStyle.gradient)
                          : i < step.rawValue ? AnyShapeStyle(PermStyle.text)
                          : AnyShapeStyle(PermStyle.text2.opacity(0.38)))
                    .frame(width: i == step.rawValue ? 22 : 7, height: 7)
            }
        }
        .animation(reduceMotion || MotionEnv.still ? nil : PermStyle.spring, value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(step.progressLabel)
    }
}

/// Back, and the six progress dots (#top).
struct PermTopBar: View {
    let step: PermissionStep
    let onBack: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Button(action: onBack) {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold))
                    .foregroundColor(PermStyle.text)
                    .frame(width: 44, height: 44).background(Circle().fill(PermStyle.fill))
            }
            .buttonStyle(PermPress(scale: 0.92))
            .accessibilityLabel("Back")
            .permAt(16, 2)
            PermDots(step: step)
                .frame(width: 393, alignment: .center)
                .permAt(0, 20)
        }
        .frame(width: 393, height: 48, alignment: .topLeading)
        .permAt(0, 50)
    }
}

/// The glass toast near the bottom (#toast, 156 from the bottom).
struct PermToast: View {
    let text: String
    var body: some View {
        Text(text).font(PermStyle.sans(14, .semibold)).foregroundColor(PermStyle.text)
            .padding(.vertical, 10).padding(.horizontal, 16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(PermStyle.glassline, lineWidth: 1))
            .fixedSize()
            .frame(width: 393)
            .permAt(0, 852 - 156 - 39)
            .transition(AnyTransition.opacity.combined(with: AnyTransition.offset(y: -8)))
            .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - The model

/// Someone on the people steps: a Lore account found from your contacts, or a contact who isn't
/// on Lore yet. Names come from your own contact card and stay on the phone.
struct PermPerson: Identifiable, Equatable {
    /// The account id (lowercased) for someone on Lore, "contact:<id>" otherwise.
    let key: String
    let name: String
    /// "@username" for someone on Lore.
    let detail: String
    let userId: String?
    /// The number to text, for someone not on Lore.
    let phone: String?
    var avatarUrl: String? = nil

    var id: String { key }
    var isOnLore: Bool { userId != nil }
    var firstName: String { String(name.split(separator: " ").first ?? Substring(name)) }
    var initial: String {
        name.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "#"
    }
    var color: Color { PermStyle.matte(for: key) }
}

/// Everything the people steps reach outside themselves. The app's by default; tests and the
/// screenshot harness pass stand-ins, so nothing touches the network or the address book.
struct PermissionStepsServices {
    var contactsStatus: () -> ContactPermission = ContactSync.permissionStatus
    var requestContacts: () async -> Bool = ContactSync.requestAccess
    var fetchContacts: () async -> [DeviceContact] = ContactSync.fetchContacts
    var matchHashes: ([[String]]) async throws -> [SBProfile] = { try await SupabaseAPI.shared.matchContactHashes($0) }
    var followingAmong: ([String]) async -> Set<String> = {
        (try? await SupabaseAPI.shared.followingAmong($0)) ?? []
    }
    var follow: (String) async -> FollowState? = { try? await SupabaseAPI.shared.follow($0) }
    /// False when it didn't reach the server.
    var unfollow: (String) async -> Bool = { id in
        do {
            try await SupabaseAPI.shared.unfollow(id)
            return true
        } catch { return false }
    }
    /// Takes back a request to follow a private account; one accepted meanwhile is unfollowed.
    var cancelRequest: (String) async -> Bool = { id in
        do {
            // Nil when it couldn't check: they may have accepted, so it's unfollowed to be sure.
            if try await SupabaseAPI.shared.cancelFollowRequest(to: id) != FollowState.none {
                try await SupabaseAPI.shared.unfollow(id)
            }
            return true
        } catch { return false }
    }
    var inviteCode: () async -> String? = { await SupabaseAPI.shared.fetchMyInviteCode() }
    var locationStatus: @MainActor () -> PermissionAnswer = {
        FirstRunLocationAsk.answer(LocationManager.shared.visits.authorizationStatus)
    }
    var motionStatus: () -> PermissionAnswer = MotionActivityReader.permission
    /// Asks for Motion & Fitness if iOS hasn't answered. True when Lore can read it.
    var requestMotion: () async -> Bool = MotionActivityReader.ask
}

/// The go-to pick, kept on this phone per account. Nobody is told they were picked.
enum GoToPeopleStore {
    struct Entry: Codable, Equatable {
        let name: String
        let userId: String?
    }

    static func key(userId: String) -> String { "lore.goToPeople.\(userId)" }

    static func save(_ people: [PermPerson], userId: String?, defaults: UserDefaults = .standard) {
        guard let userId, !userId.isEmpty else { return }
        let entries = people.map { Entry(name: $0.name, userId: $0.userId) }
        defaults.set(try? JSONEncoder().encode(entries), forKey: key(userId: userId))
    }

    static func load(userId: String?, defaults: UserDefaults = .standard) -> [Entry] {
        guard let userId, !userId.isEmpty, let data = defaults.data(forKey: key(userId: userId)) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }
}

/// A text ready for Messages.
struct PermMessageDraft: Identifiable {
    let id = UUID()
    let personKey: String
    let recipients: [String]
    let message: String
}

@MainActor
final class PermissionStepsModel: ObservableObject {
    @Published private(set) var screen: PermissionScreen
    @Published private(set) var history: [PermissionScreen] = []
    /// iOS 18's Select Contacts: only the ones shared.
    @Published private(set) var limited = false
    @Published private(set) var found = FoundOnLore(ids: [])
    @Published private(set) var foundPeople: [PermPerson] = []
    /// Private accounts asked to follow.
    @Published private(set) var requested: Set<String> = []
    /// Who is in your web on the results screen: followed, and landed.
    @Published private(set) var landed: [String] = []
    /// The go-to grid: up to eight faces.
    @Published private(set) var gridPeople: [PermPerson] = []
    /// Every contact Lore can see, for Someone else.
    @Published private(set) var everyone: [PermPerson] = []
    @Published private(set) var pick = GoToPick()
    @Published private(set) var sent: Set<String> = []
    @Published var backdrop = OnboardingBackdropState()
    @Published var toast: String? = nil
    @Published private(set) var busy = false
    /// The contact check failed (offline, say): the step offers a way on, so nobody is stuck here.
    @Published private(set) var matchFailed = false
    /// Step 5 asked iOS and waits for its answer.
    @Published private(set) var awaitingLocation = false
    /// "I changed my mind" opened Settings: coming back reads the answer again.
    private(set) var awaitingSettings = false

    let flow: PermissionStepsFlow
    let services: PermissionStepsServices
    /// The latest night's link, for Send. Nil: the plain invite.
    var latestNightLink: () async -> String? = { nil }
    var userId: () -> String? = { SupabaseAPI.shared.userId }
    /// First run ends on your profile, so its last button says so. Else it's just "Next".
    var endsOnProfile = true
    var lastAction: String { endsOnProfile ? PermissionStepsCopy.openProfile : PermissionStepsCopy.next }
    private var toastTask: Task<Void, Never>?
    /// People with a follow or unfollow on its way: two at once could land in either order.
    private var writing: Set<String> = []
    /// What the server has for the people found: followed, or asked. Not in here: neither.
    private var onServer: [String: FollowState] = [:]

    init(flow: PermissionStepsFlow, services: PermissionStepsServices = PermissionStepsServices()) {
        self.flow = flow
        self.services = services
        self.screen = flow.first
        backdrop.step = flow.first.step ?? .people
    }

    static func answer(_ p: ContactPermission) -> PermissionAnswer {
        switch p {
        case .granted: return .allowed
        case .limited: return .limited
        case .denied: return .denied
        case .notDetermined: return .notAsked
        }
    }

    /// Notifications: not asked yet, or answered (either way, so step 6 is skipped). Nil (not
    /// read yet) counts as not asked.
    static func answer(notifications status: UNAuthorizationStatus?) -> PermissionAnswer {
        switch status {
        case nil, .notDetermined?: return .notAsked
        case .denied?: return .denied
        default: return .allowed
        }
    }

    // MARK: Moving between screens

    func send(_ event: PermissionEvent) {
        let next = flow.next(after: screen, event)
        guard next != screen else { return }
        history.append(screen)
        screen = next
        if let step = next.step { backdrop.step = step }
    }

    /// Back one screen. False on the first one (the presenter goes back to step 3).
    @discardableResult
    func back() -> Bool {
        guard let previous = history.popLast() else { return false }
        screen = previous
        if let step = previous.step { backdrop.step = step }
        return true
    }

    func show(_ line: String) {
        toastTask?.cancel()
        toast = line
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: 4 · Your people

    /// "Find my people": iOS's ask if it hasn't answered, then the hashed match.
    func findMyPeople() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        var status = services.contactsStatus()
        if status == .notDetermined {
            _ = await services.requestContacts()
            status = services.contactsStatus()
        }
        let answer = Self.answer(status)
        guard answer.isYes else {
            send(.contactsAnswered(answer, onLore: 0, contacts: 0))
            return
        }
        limited = answer == .limited
        // Couldn't check: stay here, where the button tries again (and, after one try, goes on).
        guard await loadMatches() else { return }
        send(.contactsAnswered(answer, onLore: foundPeople.count, contacts: everyone.count))
    }

    /// Reads the contacts Lore can see, sends only their hashes, and lays out the results. False
    /// when the check failed: it says so, and whoever was already found stays.
    @discardableResult
    func loadMatches() async -> Bool {
        let contacts = await services.fetchContacts()
        let request = ContactHashRequest(contacts: contacts.map { (id: $0.id, phones: $0.allPhones) },
                                         hash: PhoneHash.sha256Hex)
        let matches: [SBProfile]
        do {
            matches = try await services.matchHashes(request.batches)
        } catch {
            // Couldn't ask is not "nobody is on Lore".
            show("Couldn't check your contacts. Try again.")
            matchFailed = true
            return false
        }
        let cards = Dictionary(contacts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var people: [PermPerson] = []
        var matchedCards = Set<String>()
        var seen = Set<String>()
        for m in matches where seen.insert(m.id.lowercased()).inserted {
            let cardIds = m.matchedHash.flatMap { request.contactIdsByHash[$0] } ?? []
            matchedCards.formUnion(cardIds)
            let card = cardIds.first.flatMap { cards[$0] }
            let name = card?.name ?? m.displayName ?? m.username
            people.append(PermPerson(key: m.id.lowercased(), name: name, detail: "@\(m.username)",
                                     userId: m.id, phone: nil, avatarUrl: m.avatarUrl))
        }
        let followed = Set(await services.followingAmong(people.compactMap(\.userId)).map { $0.lowercased() })
        // Read again after Add more or Back: what was tapped here stands. The server doesn't list a
        // request to a private account, or a follow still on its way, so its answer alone took
        // those back.
        var on = Set<String>()
        for key in people.map(\.key) {
            if found.isFollowed(key) {
                on.insert(key)
            } else if followed.contains(key), !writing.contains(key) {
                on.insert(key)
                onServer[key] = .following
            }
        }
        found = FoundOnLore(ids: people.map(\.key), followed: on)
        foundPeople = people
        landed = landed.filter { on.contains($0) } + found.ids.filter { on.contains($0) && !landed.contains($0) }
        let others = contacts.filter { !matchedCards.contains($0.id) }.map {
            PermPerson(key: "contact:\($0.id)", name: $0.name, detail: PermissionStepsCopy.goToInviteDetail,
                       userId: nil, phone: $0.phone)
        }
        everyone = people + others
        gridPeople = Array(everyone.prefix(8))
        return true
    }

    /// Follow or Following on one row.
    func toggleFollow(_ person: PermPerson) async {
        guard let id = person.userId else { return }
        // Only the row changes here. `settle` does every write: taking its turn (`writing`) here
        // would turn it away, and the tap would never reach the server.
        if found.isFollowed(person.key) {
            found.markUnfollowed(person.key)
            requested.remove(person.key)
            landed.removeAll { $0 == person.key }
        } else {
            found.markFollowed([person.key])
            land(person.key)
        }
        await settle(id, key: person.key)
    }

    /// Follow all: follows everyone here not followed yet, and their faces land one after another.
    /// The success moment comes as the last face lands (it flies there unless `reduceMotion`); the
    /// follows don't wait for it.
    func followAll(reduceMotion: Bool) async {
        let targets = found.followAllTargets
        guard !targets.isEmpty else {
            show("Tap Following on anyone to undo")
            return
        }
        found.markFollowed(targets)
        for (i, key) in targets.enumerated() {
            if i > 0, !reduceMotion { try? await Task.sleep(nanoseconds: 110_000_000) }
            land(key)
        }
        if reduceMotion {
            celebrateAll()
        } else {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(FaceFlightSpec.duration * 1_000_000_000))
                self?.celebrateAll()
            }
        }
        for key in targets {
            // Undone while the ones before were going out: leave them unfollowed.
            guard found.isFollowed(key),
                  let id = foundPeople.first(where: { $0.key == key })?.userId else { continue }
            await settle(id, key: key)
        }
    }

    /// Makes the server match the row, one write at a time per person. A tap while one is out only
    /// changes the row; the write that's out sees it when it lands and sends the next. A write that
    /// fails puts the row back to what the server has.
    private func settle(_ id: String, key: String) async {
        guard writing.insert(key).inserted else { return }
        defer { writing.remove(key) }
        while found.isFollowed(key) != (onServer[key] != nil) {
            if let had = onServer[key] {
                let done: Bool
                if had == .requested { done = await services.cancelRequest(id) } else { done = await services.unfollow(id) }
                if done {
                    onServer[key] = nil
                } else if !found.isFollowed(key) {
                    // Still followed (or asked) on the server: the row says so again.
                    found.markFollowed([key])
                    if had == .requested { requested.insert(key) }
                    if !landed.contains(key) { landed.append(key) }
                    show("Couldn't undo that. Try again.")
                }
            } else {
                switch await services.follow(id) {
                case .following?: onServer[key] = .following
                case .requested?: onServer[key] = .requested
                default:
                    guard found.isFollowed(key) else { return }
                    found.markUnfollowed(key)
                    landed.removeAll { $0 == key }
                    show("Couldn't follow. Try again.")
                }
            }
        }
        if onServer[key] == .requested { requested.insert(key) }
    }

    private func celebrateAll() {
        OnboardingHaptics.play(.saved)
        backdrop.pulses += 1
    }

    /// Puts someone on your web. The screen plays the landing (`PermissionStepsView.launch`), as
    /// it knows whether their face flies there first.
    private func land(_ key: String) {
        guard !landed.contains(key) else { return }
        landed.append(key)
        backdrop.landedFaces += 1
    }

    /// iOS 18's Add more: the newly shared contacts come in with the rest.
    func addedMore() async {
        await loadMatches()
    }

    // The go-to pick

    func togglePick(_ person: PermPerson) {
        switch pick.toggle(person.key) {
        case .added:
            OnboardingHaptics.play(.chip)
            backdrop.landedFaces += 1
        case .removed:
            break
        case .full:
            show(PermissionStepsCopy.goToFull)
        }
    }

    /// Someone else, from the search: on the grid in place of the last face nobody picked.
    func pickFromSearch(_ person: PermPerson) {
        if !gridPeople.contains(person) {
            if gridPeople.count < 8 {
                gridPeople.append(person)
            } else if let i = gridPeople.lastIndex(where: { pick.position(of: $0.key) == nil }) {
                gridPeople[i] = person
            } else {
                show(PermissionStepsCopy.goToFull)
                return
            }
        }
        if pick.position(of: person.key) == nil { togglePick(person) }
    }

    var pickedPeople: [PermPerson] {
        pick.picked.compactMap { key in everyone.first { $0.key == key } ?? gridPeople.first { $0.key == key } }
    }

    /// Picked people who aren't on Lore yet: they get Send.
    var invitees: [PermPerson] { pickedPeople.filter { !$0.isOnLore } }

    /// Done: the inner ring is set (kept on this phone), then on to places.
    func finishGoTo(reduceMotion: Bool) async {
        guard pick.canFinish else {
            show("Tap the people you go out with most")
            return
        }
        GoToPeopleStore.save(pickedPeople, userId: userId())
        OnboardingHaptics.play(.saved)
        backdrop.pulses += 1
        show(PermissionStepsCopy.goToSet)
        if !reduceMotion { try? await Task.sleep(nanoseconds: 620_000_000) }
        send(.goToDone)
    }

    func skipGoTo() { send(.goToDone) }

    /// On from "Find my people" when the check couldn't reach Lore.
    func goOnWithoutMatches() { send(.contactsAnswered(.allowed, onLore: 0, contacts: 0)) }

    /// Send: Messages with the latest night's link (or the plain invite), to this person.
    func draft(for person: PermPerson) async -> PermMessageDraft? {
        guard let phone = person.phone else { return nil }
        let link = await latestNightLink()
        var code: String? = nil
        if link == nil { code = await services.inviteCode() }
        return PermMessageDraft(personKey: person.key, recipients: [phone],
                                message: PermissionStepsCopy.inviteMessage(nightLink: link, inviteCode: code))
    }

    func messageFinished(_ draft: PermMessageDraft, sent didSend: Bool) {
        guard didSend else { return }
        sent.insert(draft.personKey)
        OnboardingHaptics.play(.saved)
    }

    // MARK: 5 · Your places

    /// "Turn on location". `asked` is false when iOS had answered already, so nothing came up.
    func turnOnLocation(asked: Bool) {
        if asked {
            awaitingLocation = true
        } else {
            send(.locationAnswered(granted: services.locationStatus().isYes))
        }
    }

    /// Core Location answered while step 5 was waiting.
    func locationAnswered() {
        guard awaitingLocation else { return }
        awaitingLocation = false
        send(.locationAnswered(granted: services.locationStatus().isYes))
    }

    func turnOnMotion() async {
        guard !busy else { return }
        busy = true
        let granted = await services.requestMotion()
        busy = false
        send(.motionAnswered(granted: granted))
    }

    // MARK: After a no

    /// "I changed my mind". iOS asks only once, so this opens Lore's page in Settings.
    func changeMind(openSettings: () -> Void) {
        awaitingSettings = true
        openSettings()
    }

    /// Back from Settings: what they turned on moves the step on; anything else leaves it here.
    func returnedFromSettings(notificationsAllowed: Bool) async {
        guard awaitingSettings else { return }
        awaitingSettings = false
        switch screen {
        case .peopleLater:
            if Self.answer(services.contactsStatus()).isYes { await findMyPeople() }
        case .placesLater:
            if services.locationStatus().isYes { send(.locationAnswered(granted: true)) }
        case .motionLater:
            if services.motionStatus().isYes { send(.motionAnswered(granted: true)) }
        case .notifyDone(on: false):
            if notificationsAllowed { notificationsAnswered(granted: true) }
        default:
            break
        }
    }

    // MARK: 6 · The morning after

    func notificationsAnswered(granted: Bool) {
        send(.notificationsAnswered(granted: granted))
        if granted {
            OnboardingHaptics.play(.saved)
            backdrop.pulses += 1
        }
    }
}

// MARK: - The web (.orbit)

/// One face on a web, at an angle on one of its rings.
struct PermOrbitFace: Identifiable {
    let id: String
    let initial: String
    let color: Color
    let ring: Int
    /// Degrees, clockwise from three o'clock (as the mockup's `a`).
    let angle: Double
    var size: CGFloat = 44
    var look: PermFace.Look = .plain
    var label: String? = nil
    var sub: String? = nil
}

/// A face spiralling in from off screen onto its ring (the mockup's spiralIn): `t` 0 to 1, eased
/// out, a turn and a half of a radian on the way.
struct SpiralIn: ViewModifier, Animatable {
    var t: Double
    let cx: CGFloat
    let cy: CGFloat
    let x: CGFloat
    let y: CGFloat
    let reduceMotion: Bool

    var animatableData: Double {
        get { t }
        set { t = newValue }
    }

    @ViewBuilder func body(content: Content) -> some View {
        if reduceMotion {
            content.position(x: x, y: y).opacity(t)
        } else {
            let dx = Double(x - cx), dy = Double(y - cy)
            let r = (dx * dx + dy * dy).squareRoot(), a = atan2(dy, dx)
            let e = 1 - pow(1 - t, 3)
            let rr = r + (330 - r) * (1 - e), aa = a - (1 - e) * 1.5
            content
                .position(x: cx + CGFloat(cos(aa) * rr), y: cy + CGFloat(sin(aa) * rr))
                .opacity(min(1, t * 4))
        }
    }
}

/// Where each row's face is on "Already on Lore", by person: a followed face flies from there.
struct PermRowFaceKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGPoint>] = [:]
    static func reduce(value: inout [String: Anchor<CGPoint>], nextValue: () -> [String: Anchor<CGPoint>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// One moment of a face's flight from its row to your web (`FaceFlightSpec`): `t` 0 to 1.
struct FaceFlight: ViewModifier, Animatable {
    var t: Double
    let from: CirclePoint
    let to: CirclePoint

    var animatableData: Double {
        get { t }
        set { t = newValue }
    }

    func body(content: Content) -> some View {
        let at = FaceFlightSpec.point(from: from, to: to, progress: t)
        return content
            .scaleEffect(CGFloat(FaceFlightSpec.scale(progress: t)))
            .position(x: CGFloat(at.x), y: CGFloat(at.y))
    }
}

/// A followed face on its way from the list to your web. It takes off when it appears.
struct PermFlyingFace: View {
    let face: PermOrbitFace
    let from: CirclePoint
    let to: CirclePoint
    @State private var t = 0.0

    var body: some View {
        PermFace(initial: face.initial, color: face.color, size: CGFloat(FaceFlightSpec.rowSize))
            .modifier(FaceFlight(t: t, from: from, to: to))
            .onAppear {
                withAnimation(.linear(duration: FaceFlightSpec.duration)) { t = 1 }
            }
    }
}

/// A web: you in the middle, its rings, a breathing glow and the faces on it.
struct PermOrbit: View {
    let height: CGFloat
    let cx: CGFloat
    let cy: CGFloat
    /// Each ring's horizontal and vertical radius.
    let rings: [CGSize]
    let me: String
    var centerSize: CGFloat = 64
    var glow: CGFloat = 0
    let faces: [PermOrbitFace]
    /// Faces that are on their ring; the rest are on their way (or not shown yet).
    let arrived: Set<String>
    /// Each face's landing pop (1 at rest).
    var scales: [String: CGFloat] = [:]
    var label: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    private func point(_ f: PermOrbitFace) -> CGPoint {
        let r = rings[min(f.ring, rings.count - 1)], a = f.angle * .pi / 180
        return CGPoint(x: cx + r.width * CGFloat(cos(a)), y: cy + r.height * CGFloat(sin(a)))
    }

    private var ringOpacity: [Double] { scheme == .dark ? [0.22, 0.13, 0.08] : [0.3, 0.2, 0.12] }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if glow > 0 {
                Circle()
                    .fill(RadialGradient(stops: [
                        .init(color: PermStyle.hexColor(0xF9A8C9, 0.4), location: 0),
                        .init(color: PermStyle.hexColor(0xFFCBA4, 0.18), location: 0.5),
                        .init(color: PermStyle.hexColor(0xCDB4F6, 0.06), location: 0.75),
                        .init(color: .clear, location: 1),
                    ], center: .center, startRadius: 0, endRadius: glow))
                    .frame(width: glow * 2, height: glow * 2)
                    .scaleEffect(breathe ? 1.06 : 0.94)
                    .opacity((breathe ? 1 : 0.8) * 0.75)
                    .position(x: cx, y: cy)
            }
            ForEach(rings.indices, id: \.self) { i in
                Ellipse()
                    .stroke(PermStyle.text2.opacity(ringOpacity[min(i, 2)]),
                            style: i == 2 ? StrokeStyle(lineWidth: 1, lineCap: .round, dash: [2, 6]) : StrokeStyle(lineWidth: 1))
                    .frame(width: rings[i].width * 2, height: rings[i].height * 2)
                    .position(x: cx, y: cy)
            }
            PermFace(initial: String(me.first(where: { $0.isLetter }) ?? "Y").uppercased(),
                     color: PermStyle.hexColor(0xC27C93), size: centerSize, look: .center)
                .position(x: cx, y: cy)
            ForEach(faces) { f in
                let p = point(f)
                VStack(spacing: 5) {
                    PermFace(initial: f.initial, color: f.color, size: f.size, look: f.look)
                        .scaleEffect(scales[f.id] ?? 1)
                    if let label = f.label {
                        VStack(spacing: 0) {
                            Text(label).font(PermStyle.sans(12.5, .semibold)).foregroundColor(PermStyle.text)
                            if let sub = f.sub {
                                Text(sub).font(PermStyle.mono(10.5)).foregroundColor(PermStyle.text2)
                            }
                        }
                        .fixedSize()
                    }
                }
                // The face's center sits on the ring; its label hangs below.
                .frame(width: 120, height: f.size + 40, alignment: .top)
                .modifier(SpiralIn(t: arrived.contains(f.id) ? 1 : 0, cx: cx, cy: cy + 20,
                                   x: p.x, y: p.y + 20, reduceMotion: reduceMotion))
            }
        }
        .frame(width: 393, height: height, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .onAppear {
            guard !reduceMotion, !MotionEnv.still, glow > 0 else { return }
            withAnimation(.easeInOut(duration: 5).repeatForever(autoreverses: true)) { breathe = true }
        }
    }
}

// MARK: - The map (.mapc)

struct PermMapCard: View {
    /// Pins on the map so far, and their labels.
    let dropped: Set<Int>
    let labeled: Set<Int>
    let skyShown: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let size = CGSize(width: 353, height: 282)
    static let pins: [(x: CGFloat, y: CGFloat, right: Bool)] = [(72, 252, true), (132, 150, true), (300, 202, false)]
    static let stars: [(CGFloat, CGFloat)] = [(40, 22), (78, 46), (120, 18), (168, 38), (214, 14), (250, 50),
                                              (62, 80), (190, 70), (140, 60), (320, 80), (24, 58)]

    var body: some View {
        let dark = scheme == .dark
        let w = Self.size.width, h = Self.size.height
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                ctx.fill(Path(CGRect(x: 0, y: 0, width: 26, height: h)),
                         with: .color(dark ? PermStyle.hexColor(0x151C26, 0.6) : PermStyle.hexColor(0xCFDDEA, 0.7)))
                var park = Path()
                park.move(to: CGPoint(x: 196, y: 236)); park.addLine(to: CGPoint(x: 238, y: 222))
                park.addLine(to: CGPoint(x: 248, y: 252)); park.addLine(to: CGPoint(x: 206, y: 264)); park.closeSubpath()
                ctx.fill(park, with: .color(dark ? PermStyle.hexColor(0x1D2620, 0.6) : PermStyle.hexColor(0xDCE6D8, 0.7)))
                let st = dark ? PermStyle.hexColor(0x464650, 0.55) : Color.white.opacity(0.85)
                let st2 = dark ? PermStyle.hexColor(0x3C3C46, 0.45) : Color.white.opacity(0.7)
                let wide: [(CGPoint, CGPoint)] = [(CGPoint(x: 26, y: h - 10), CGPoint(x: w, y: 70)),
                                                  (CGPoint(x: 60, y: 0), CGPoint(x: 170, y: h)),
                                                  (CGPoint(x: 26, y: 112), CGPoint(x: w, y: 168))]
                let thin: [(CGPoint, CGPoint)] = [(CGPoint(x: 210, y: 0), CGPoint(x: 282, y: h)),
                                                  (CGPoint(x: 26, y: 200), CGPoint(x: w, y: 236)),
                                                  (CGPoint(x: 110, y: 0), CGPoint(x: 40, y: h)),
                                                  (CGPoint(x: 26, y: 36), CGPoint(x: 300, y: h))]
                for (a, b) in wide {
                    var p = Path(); p.move(to: a); p.addLine(to: b)
                    ctx.stroke(p, with: .color(st), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                }
                for (a, b) in thin {
                    var p = Path(); p.move(to: a); p.addLine(to: b)
                    ctx.stroke(p, with: .color(st2), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
            }
            .frame(width: w, height: h)

            // The sky over Smalls, fading in once the stops are down.
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [PermStyle.hexColor(0x0F0D1A), PermStyle.hexColor(0x17171B, 0)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(width: w, height: 120)
                ForEach(Self.stars.indices, id: \.self) { i in
                    Circle().fill(PermStyle.hexColor(0xFFF5E6)).frame(width: 2.4, height: 2.4)
                        .opacity(0.35 + Double(i % 4) * 0.15)
                        .permAt(Self.stars[i].0, Self.stars[i].1)
                }
                Circle()
                    .fill(RadialGradient(stops: [.init(color: PermStyle.hexColor(0xFFF7E8), location: 0),
                                                 .init(color: PermStyle.hexColor(0xF0DFC2), location: 0.6),
                                                 .init(color: PermStyle.hexColor(0xCDB89A), location: 1)],
                                         center: UnitPoint(x: 0.38, y: 0.38), startRadius: 0, endRadius: 16))
                    .frame(width: 26, height: 26)
                    .shadow(color: PermStyle.hexColor(0xFFECC8, 0.45), radius: 11)
                    .permAt(w - 34 - 26, 22)
                Text("the sky over Smalls, 1:20 AM")
                    .font(PermStyle.mono(10.5)).foregroundColor(PermStyle.hexColor(0xF1E9DE))
                    .padding(.vertical, 2).padding(.horizontal, 8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(PermStyle.hexColor(0x100D18, 0.82)))
                    .fixedSize()
                    .frame(width: w - 14, alignment: .trailing)
                    .permAt(0, 56)
            }
            .opacity(skyShown ? 1 : 0)

            ForEach(Self.pins.indices, id: \.self) { i in
                pin(i)
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .background(dark ? PermStyle.hexColor(0x17171B, 0.42) : PermStyle.hexColor(0xEDEAE6, 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(PermStyle.glassline, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Map of the West Village with three stops: Bar Pisellino at 9:10 PM, Employees Only at 11:05 PM, Smalls at 1:20 AM, and the moon over the last one.")
    }

    @ViewBuilder private func pin(_ i: Int) -> some View {
        let p = Self.pins[i], stop = PermissionStepsCopy.placesStops[i]
        let down = dropped.contains(i)
        ZStack(alignment: .topLeading) {
            Ellipse().fill(Color.black.opacity(0.35)).frame(width: 14, height: 6)
                .scaleEffect(down ? 1 : 0.2).opacity(down ? 1 : 0)
                .permAt(p.x - 7, p.y - 3)
            ZStack {
                UnevenRoundedRectangle(topLeadingRadius: 17, bottomLeadingRadius: 4,
                                       bottomTrailingRadius: 17, topTrailingRadius: 17, style: .circular)
                    .fill(PermStyle.gradient)
                    .frame(width: 34, height: 34)
                    .rotationEffect(.degrees(-45))
                    .shadow(color: .black.opacity(0.35), radius: 7, y: 6)
                Text("\(i + 1)").font(PermStyle.mono(14, .medium)).foregroundColor(PermStyle.ink)
            }
            .frame(width: 34, height: 34)
            .offset(y: down || reduceMotion ? 0 : -90)
            .opacity(down ? 1 : 0)
            .permAt(p.x - 17, p.y - 42)
            VStack(alignment: .leading, spacing: 0) {
                Text(stop.name).font(PermStyle.sans(13, .semibold)).foregroundColor(PermStyle.text)
                Text(stop.time).font(PermStyle.mono(10.5)).foregroundColor(PermStyle.text2)
            }
            .padding(.top, 5).padding(.bottom, 6).padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(PermStyle.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(PermStyle.glassline, lineWidth: 1))
            .fixedSize()
            .opacity(labeled.contains(i) ? 1 : 0)
            .offset(y: labeled.contains(i) || reduceMotion ? 0 : 6)
            .frame(width: p.right ? nil : p.x - 22, alignment: .trailing)
            .permAt(p.right ? p.x + 22 : 0, p.y - 38)
        }
    }
}

// MARK: - The lock screen (.lock)

struct PermLockPreview: View {
    /// The push is on the lock screen, and Sam's take has folded into it.
    let pushShown: Bool
    let alsoShown: Bool
    var empty = false
    var ok = false
    var date = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var dateLine: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "EEEE, MMMM d"
        return f.string(from: date)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            EllipticalGradient(stops: [.init(color: PermStyle.hexColor(0x2A1A2E), location: 0),
                                       .init(color: PermStyle.hexColor(0x120E16), location: 0.7)],
                               center: UnitPoint(x: 0.5, y: 0.6), startRadiusFraction: 0, endRadiusFraction: 1)
            LinearGradient(colors: [PermStyle.hexColor(0x0A080E, 0.18), PermStyle.hexColor(0x0A080E, 0.28)],
                           startPoint: .top, endPoint: .bottom)
            Text(dateLine).font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                .frame(width: 353).permAt(0, 26)
            Text(PermissionStepsCopy.notifyTime).font(.system(size: 82, weight: .semibold)).tracking(-1.64)
                .foregroundColor(.white).frame(width: 353, height: 96).permAt(0, 44)
            if !empty {
                notification
                    .frame(width: 329)
                    .offset(y: pushShown ? 0 : (reduceMotion ? 0 : -150))
                    .scaleEffect(pushShown || reduceMotion ? 1 : 0.96)
                    .opacity(pushShown ? 1 : 0)
                    .permAt(12, 162)
            }
            if ok {
                Image(systemName: "checkmark").font(.system(size: 18, weight: .heavy)).foregroundColor(PermStyle.ink)
                    .frame(width: 44, height: 44).background(Circle().fill(PermStyle.gradient))
                    .permAt(353 / 2 - 22, 276)
            }
        }
        .frame(width: 353, height: 340, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(empty ? "Lock screen, 11:00. No notifications."
                            : "Lock screen, 11:00. One notification from Lore: \(PermissionStepsCopy.pushTitle) \(PermissionStepsCopy.pushBody) Also: \(PermissionStepsCopy.pushAlso).")
    }

    private var notification: some View {
        HStack(alignment: .top, spacing: 11) {
            Text("lore.").font(.system(size: 13, weight: .semibold, design: .serif)).italic()
                .foregroundColor(PermStyle.ink)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(PermStyle.gradient))
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(PermissionStepsCopy.pushTitle).font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 4)
                    Text("now").font(.system(size: 13)).foregroundColor(.white.opacity(0.72))
                }
                Text(PermissionStepsCopy.pushBody).font(.system(size: 15))
                    .fixedSize(horizontal: false, vertical: true)
                if alsoShown {
                    VStack(alignment: .leading, spacing: 0) {
                        Rectangle().fill(Color.white.opacity(0.22)).frame(height: 0.5)
                        HStack(spacing: 7) {
                            PermFace(initial: "S", color: PermStyle.hexColor(0x8E7DB6), size: 20)
                            Text(PermissionStepsCopy.pushAlso).font(.system(size: 14))
                        }
                        .padding(.top, 6)
                    }
                    .padding(.top, 6)
                    .transition(AnyTransition.opacity.combined(with: AnyTransition.move(edge: .top)))
                }
            }
            .foregroundColor(.white)
        }
        .padding(.top, 12).padding(.trailing, 14).padding(.bottom, 13).padding(.leading, 12)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(PermStyle.hexColor(0x3C3842, 0.62)))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

// MARK: - The steps

/// First run's steps 4 to 6, as one full-screen cover after Add past nights (step 3).
struct PermissionStepsView: View {
    @StateObject private var model: PermissionStepsModel
    @ObservedObject private var location = LocationManager.shared
    /// Your first name or username, for the face in the middle of your web.
    let myName: String
    /// People already known before contacts (the friend whose invite you used): on the web first.
    var knownFaces: [PermPerson] = []
    /// False for screenshots: every screen shows its final frame.
    var animates = true
    /// Back on the first screen: step 3 again.
    var onBack: () -> Void = {}
    /// The steps are over: the profile opens.
    var onFinish: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var arrived: Set<String> = []
    @State private var scales: [String: CGFloat] = [:]
    /// On "Already on Lore": the followed faces that are on your web; the rest are still flying
    /// there. Nil on every other screen, and until this one is up: everyone followed is there.
    @State private var settled: Set<String>? = nil
    @State private var dropped: Set<Int> = []
    @State private var labeled: Set<Int> = []
    @State private var skyShown = false
    @State private var pushShown = false
    @State private var alsoShown = false
    @State private var draft: PermMessageDraft? = nil
    /// Someone's text is being written: a second tap meanwhile opened another over it.
    @State private var drafting = false
    @State private var shareText: PermShareText? = nil
    @State private var searching = false
    @State private var addingMore = false

    init(model: PermissionStepsModel, myName: String, knownFaces: [PermPerson] = [],
         animates: Bool = true, onBack: @escaping () -> Void = {}, onFinish: @escaping () -> Void = {}) {
        _model = StateObject(wrappedValue: model)
        self.myName = myName
        self.knownFaces = knownFaces
        self.animates = animates
        self.onBack = onBack
        self.onFinish = onFinish
    }

    private var still: Bool { !animates || reduceMotion || MotionEnv.still }

    /// The mockup's canvas has its type at fixed sizes, drawn for the default text size. At any
    /// larger one the same steps are a scrolling page instead, with type that grows.
    static func usesLargeText(_ size: DynamicTypeSize) -> Bool { size > .large }

    /// Whether that page has the drawings (your web, the map, the lock screen): up to the
    /// accessibility sizes, where the words need the room.
    static func showsDrawings(_ size: DynamicTypeSize) -> Bool { !size.isAccessibilitySize }

    @ViewBuilder private var stage: some View {
        if Self.usesLargeText(typeSize) {
            largeText
        } else {
            canvas
        }
    }

    private var canvas: some View {
        PermCanvas {
            PermAura()
            OnboardingBackdrop(state: model.backdrop)
                .frame(width: 393, height: 700)
            ZStack(alignment: .topLeading) { screen }
                .frame(width: 393, height: 852, alignment: .topLeading)
                .id(screenKey)
                .transition(reduceMotion ? AnyTransition.opacity
                            : AnyTransition.asymmetric(insertion: AnyTransition.opacity.combined(with: AnyTransition.offset(x: 60)),
                                                       removal: AnyTransition.opacity))
            if let step = model.screen.step {
                PermTopBar(step: step) { if !model.back() { onBack() } }
            }
            if let toast = model.toast { PermToast(text: toast) }
        }
    }

    var body: some View {
        stage
        .background(PermStyle.bg.ignoresSafeArea())
        .animation(reduceMotion ? .easeOut(duration: 0.25) : .timingCurve(0.2, 0.9, 0.25, 1, duration: 0.42),
                   value: screenKey)
        .animation(.easeOut(duration: 0.3), value: model.toast)
        .task(id: screenKey) { await play() }
        .onChange(of: location.authorizationAnswers) { _, _ in model.locationAnswered() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await returned() } }
        }
        .onChange(of: model.landed) { old, new in launch(old: old, new: new) }
        // From the start too: opened with nothing left to ask, it's an empty screen with no way out.
        .onChange(of: model.screen, initial: true) { _, s in if s == .finished { onFinish() } }
        .sheet(item: $draft) { d in
            MessageComposer(recipients: d.recipients, message: d.message) { outcome in
                draft = nil
                model.messageFinished(d, sent: outcome == .sent)
            }
            .ignoresSafeArea()
        }
        .sheet(item: $shareText) { s in ShareSheet(items: [s.text]) }
        .sheet(isPresented: $searching) {
            PermContactSearch(people: model.everyone) { person in
                searching = false
                model.pickFromSearch(person)
            }
        }
        .modifier(PermAddMorePicker(isPresented: $addingMore) { Task { await model.addedMore() } })
    }

    private var screenKey: String {
        switch model.screen {
        case .peoplePrime: return "prime"
        case .peopleLater: return "later"
        case .peopleFound: return "found"
        case .peopleGoTo: return "goto"
        case .placesPrime: return "places"
        case .placesLater: return "places-later"
        case .motionPrime: return "motion"
        case .motionLater: return "motion-later"
        case .notifyPrime: return "notify"
        case .notifyDone(let on): return on ? "notify-on" : "notify-off"
        case .finished: return "finished"
        }
    }

    @ViewBuilder private var screen: some View {
        switch model.screen {
        case .peoplePrime: prime
        case .peopleLater: later
        case .peopleFound: found
        case .peopleGoTo: goTo
        case .placesPrime: places
        case .placesLater:
            withoutPlaces(title: PermissionStepsCopy.placesLaterTitle, sub: PermissionStepsCopy.placesLaterSubtitle,
                          symbols: Self.placesLaterSymbols, rows: PermissionStepsCopy.placesLaterRows)
        case .motionPrime: motion
        case .motionLater:
            withoutPlaces(title: PermissionStepsCopy.motionLaterTitle, sub: PermissionStepsCopy.motionLaterSubtitle,
                          symbols: Self.motionLaterSymbols, rows: PermissionStepsCopy.motionLaterRows)
        case .notifyPrime: notify
        case .notifyDone(let on): notifyDone(on: on)
        case .finished: EmptyView()
        }
    }

    // MARK: Motion

    /// Each screen's entrance, at the mockup's timings. Still: the final frame at once.
    private func play() async {
        settled = model.screen == .peopleFound ? Set(model.landed) : nil
        switch model.screen {
        case .peoplePrime:
            arrived = []
            let faces = primeFaces
            if still {
                withAnimation(reduceMotion && animates ? .easeOut(duration: 0.22) : nil) { arrived = Set(faces.map(\.id)) }
                return
            }
            for (i, f) in faces.enumerated() {
                try? await Task.sleep(nanoseconds: UInt64((i == 0 ? 350 : 420)) * 1_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.linear(duration: 1.15)) { _ = arrived.insert(f.id) }
                let id = f.id
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_150_000_000)
                    pop(id)
                    model.backdrop.landedFaces += 1
                    OnboardingHaptics.play(.faceLanded)
                }
            }
        case .peopleLater:
            arrived = []
        case .placesPrime:
            dropped = []; labeled = []; skyShown = false
            if still {
                dropped = [0, 1, 2]; labeled = [0, 1, 2]
                withAnimation(reduceMotion && animates ? .easeOut(duration: 0.2) : nil) { skyShown = true }
                return
            }
            for i in 0..<3 {
                let start = 400 + i * 620
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(start) * 1_000_000)
                    withAnimation(.timingCurve(0.5, 0, 0.6, 1, duration: 0.64)) { _ = dropped.insert(i) }
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    OnboardingHaptics.play(.chip)
                    model.backdrop.landedFaces += 1
                    try? await Task.sleep(nanoseconds: 70_000_000)
                    withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.38)) { _ = labeled.insert(i) }
                }
            }
            try? await Task.sleep(nanoseconds: 2_300_000_000)
            withAnimation(.easeInOut(duration: 0.9)) { skyShown = true }
        case .notifyPrime:
            pushShown = false; alsoShown = false
            if still {
                withAnimation(reduceMotion && animates ? .easeOut(duration: 0.22) : nil) { pushShown = true; alsoShown = true }
                return
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.76)) { pushShown = true }
            try? await Task.sleep(nanoseconds: 400_000_000)
            OnboardingHaptics.play(.open)
            model.backdrop.pulses += 1
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.52)) { alsoShown = true }
        case .notifyDone(let on):
            pushShown = still || !on
            alsoShown = true
            guard on, !still else { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.5)) { pushShown = true }
        default:
            break
        }
    }

    /// A face's landing: squeezed to 0.6, then springing past 1 and back (the mockup's `land`).
    private func pop(_ key: String) {
        guard !still else { return }
        scales[key] = 0.6
        DispatchQueue.main.async {
            withAnimation(.interpolatingSpring(stiffness: 260, damping: 11)) { scales[key] = 1 }
        }
    }

    /// New follows on "Already on Lore": their faces lift off the list and fly to your web. With
    /// Reduce Motion, or on the larger-text page, they're there at once.
    private func launch(old: [String], new: [String]) {
        guard let there = settled else { return }
        settled = there.intersection(new)
        let fresh = new.filter { !old.contains($0) }
        guard !fresh.isEmpty else { return }
        if still || Self.usesLargeText(typeSize) {
            touchDown(fresh)
            return
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(FaceFlightSpec.duration * 1_000_000_000))
            touchDown(fresh)
        }
    }

    /// The faces are on your web, unless they were unfollowed on the way or the screen is gone.
    private func touchDown(_ keys: [String]) {
        guard let there = settled else { return }
        let here = keys.filter { model.landed.contains($0) }
        guard !here.isEmpty else { return }
        settled = there.union(here)
        for key in here { pop(key) }
        OnboardingHaptics.play(.faceLanded)
    }

    // MARK: 4 · Your people

    /// The faces that assemble on the first screen: anyone already known, then dashed places
    /// for the people still to find (the mockup's slots).
    private var primeFaces: [PermOrbitFace] {
        let slots: [(ring: Int, angle: Double, size: CGFloat, look: PermFace.Look)] = [
            (0, -50, 44, .inner), (0, 205, 44, .inner), (1, 10, 44, .plain), (1, 110, 44, .plain), (2, -140, 36, .plain),
        ]
        return slots.indices.map { i in
            let s = slots[i]
            if i < knownFaces.count {
                let p = knownFaces[i]
                return PermOrbitFace(id: p.key, initial: p.initial, color: p.color, ring: s.ring, angle: s.angle,
                                     size: s.size, look: s.look, label: p.firstName, sub: p.detail.isEmpty ? nil : p.detail)
            }
            return PermOrbitFace(id: "slot-\(i)", initial: "", color: .clear, ring: s.ring, angle: s.angle,
                                 size: s.size, look: .ghost)
        }
    }

    private var bigWeb: [CGSize] { [CGSize(width: 82, height: 82), CGSize(width: 128, height: 128), CGSize(width: 170, height: 170)] }

    private var primeOrbit: some View {
        PermOrbit(height: 380, cx: 196, cy: 188, rings: bigWeb, me: myName, centerSize: 72, glow: 120,
                  faces: primeFaces, arrived: arrived, scales: scales,
                  label: "Your web: you in the middle, and the people Lore finds around you.")
    }

    private var laterOrbit: some View {
        PermOrbit(height: 380, cx: 196, cy: 188, rings: bigWeb, me: myName, centerSize: 72, glow: 90,
                  faces: [], arrived: [], label: "You, at the center of your web. It fills in as you log nights.")
    }

    private var prime: some View {
        ZStack(alignment: .topLeading) {
            PermTitle(plain: PermissionStepsCopy.peopleTitle + "\n", emphasis: PermissionStepsCopy.peopleTitleEmphasis).permAt(24, 108)
            PermSub(text: PermissionStepsCopy.peopleSubtitle).permAt(24, 192)
            primeOrbit.permAt(0, 222)
            VStack(alignment: .leading, spacing: 0) {
                PermTrust(symbol: "lock", lead: PermissionStepsCopy.privacyLead, bold: PermissionStepsCopy.privacyBold,
                          tail: PermissionStepsCopy.privacyDetail)
                // Its own element (PermTrust reads as one), so VoiceOver reads it as a link.
                PermPrivacyLink(font: PermStyle.sans(13))
                    .padding(.leading, 28) // under the line, past the lock
            }
            .permAt(24, 620)
            PermCTA(title: PermissionStepsCopy.peopleAction, look: model.busy ? .disabled : .gradient) {
                Task { await model.findMyPeople() }
            }
            .permAt(24, 716)
            if model.matchFailed {
                PermLater(title: PermissionStepsCopy.goOnWithout) { model.goOnWithoutMatches() }.permAt(24, 782)
            }
        }
    }

    private var later: some View {
        ZStack(alignment: .topLeading) {
            PermTitle(plain: PermissionStepsCopy.laterTitle).permAt(24, 108)
            PermSub(text: PermissionStepsCopy.laterSubtitle).permAt(24, 156)
            laterOrbit.permAt(0, 222)
            PermTrust(symbol: "person.2", lead: PermissionStepsCopy.laterLead, bold: PermissionStepsCopy.laterBold,
                      tail: PermissionStepsCopy.laterTail)
                .permAt(24, 620)
            changedMindButtons
        }
    }

    /// After a no: change your mind (Settings, as iOS asks only once), or go on.
    @ViewBuilder private var changedMindButtons: some View {
        PermCTA(title: PermissionStepsCopy.changedMind, identifier: "perm.changedMind") { changeMind() }.permAt(24, 716)
        PermLater(title: PermissionStepsCopy.goOnWithout) { model.send(.next) }.permAt(24, 782)
    }

    private func changeMind() {
        model.changeMind {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            openURL(url)
        }
    }

    private static let miniSlots: [(ring: Int, angle: Double)] = [(0, 145), (0, 35), (0, 215), (0, 325), (1, 180), (1, 0)]

    private static let miniRings = [CGSize(width: 112, height: 38), CGSize(width: 172, height: 50)]
    /// The small web's middle in its own frame, and where that frame sits on the canvas.
    private static let miniCenter = CGPoint(x: 196, y: 60)
    private static let miniTop: CGFloat = 176
    /// The list on the canvas, top to bottom.
    private static let listTop: CGFloat = 378
    private static let listHeight: CGFloat = 852 - 146 - 378

    /// The first six people followed, each in a place on the small web.
    private var foundFaces: [PermOrbitFace] {
        model.landed.prefix(Self.miniSlots.count).enumerated().compactMap { i, key in
            guard let p = model.foundPeople.first(where: { $0.key == key }) else { return nil }
            let s = Self.miniSlots[i]
            return PermOrbitFace(id: key, initial: p.initial, color: p.color, ring: s.ring, angle: s.angle,
                                 size: CGFloat(FaceFlightSpec.webSize))
        }
    }

    private var foundOrbit: some View {
        let faces = foundFaces
        let names = faces.compactMap { f in model.foundPeople.first { $0.key == f.id }?.firstName }
        return PermOrbit(height: 120, cx: Self.miniCenter.x, cy: Self.miniCenter.y, rings: Self.miniRings,
                         me: myName, centerSize: 52, glow: 60, faces: faces,
                         arrived: settled ?? Set(faces.map(\.id)), scales: scales,
                         label: names.isEmpty ? "Your web: you." : "Your web: you and " + names.joined(separator: ", ") + ".")
    }

    /// A face's place on the small web, on the canvas.
    private func miniPoint(_ f: PermOrbitFace) -> CirclePoint {
        let ring = Self.miniRings[min(f.ring, Self.miniRings.count - 1)], a = f.angle * .pi / 180
        return CirclePoint(x: Double(Self.miniCenter.x) + Double(ring.width) * cos(a),
                           y: Double(Self.miniTop + Self.miniCenter.y) + Double(ring.height) * sin(a))
    }

    /// The faces between the list and the web, over the whole screen.
    private func flights(_ rows: [String: Anchor<CGPoint>]) -> some View {
        let flying: [PermOrbitFace] = settled.map { there in foundFaces.filter { !there.contains($0.id) } } ?? []
        return GeometryReader { geo in
            ForEach(flying) { f in
                if let row = rows[f.id] {
                    PermFlyingFace(face: f, from: takeoff(geo[row]), to: miniPoint(f))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func takeoff(_ row: CGPoint) -> CirclePoint {
        FaceFlightSpec.start(row: CirclePoint(x: Double(row.x), y: Double(row.y)),
                             listTop: Double(Self.listTop), listBottom: Double(Self.listTop + Self.listHeight))
    }

    private var found: some View {
        foundCanvas.overlayPreferenceValue(PermRowFaceKey.self, alignment: .topLeading) { rows in flights(rows) }
    }

    private var foundCanvas: some View {
        ZStack(alignment: .topLeading) {
            PermTitle(plain: PermissionStepsCopy.foundTitle).permAt(24, 108)
            PermSub(text: model.limited ? PermissionStepsCopy.foundSubtitleLimited : PermissionStepsCopy.foundSubtitle)
                .permAt(24, 150)
            foundOrbit.permAt(0, Self.miniTop)
            followAllButton.permAt(24, 306)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(Array(model.foundPeople.enumerated()), id: \.element.id) { i, p in
                        foundRow(p, first: i == 0)
                    }
                    if model.foundPeople.isEmpty {
                        Text(PermissionStepsCopy.foundNone).font(PermStyle.sans(13)).foregroundColor(PermStyle.text2)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 10)
                    }
                    if model.limited { addMoreRow }
                    Color.clear.frame(height: 30)
                }
            }
            .frame(width: 369, height: Self.listHeight)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 1 - 26 / 328),
                                         .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .permAt(12, Self.listTop)
            PermCTA(title: PermissionStepsCopy.next, identifier: "perm.next") { model.send(.next) }.permAt(24, 716)
        }
    }

    private var followAllButton: some View {
        let done = model.found.allFollowed
        return Button {
            Task { await model.followAll(reduceMotion: still) }
        } label: {
            HStack(spacing: 10) {
                if done {
                    Image(systemName: "checkmark").font(.system(size: 18, weight: .heavy)).foregroundColor(PermStyle.check)
                    Text(PermissionStepsCopy.allFollowed).font(PermStyle.sans(19, .bold))
                } else {
                    Text(PermissionStepsCopy.followAll).font(PermStyle.sans(19, .bold))
                    Text(PermissionStepsCopy.followAllDetail).font(PermStyle.mono(12.5)).opacity(0.78)
                }
            }
            .foregroundColor(done ? PermStyle.text : PermStyle.ink)
            .frame(width: 345, height: 60)
            .background {
                if done {
                    Capsule().fill(PermStyle.card).overlay(Capsule().strokeBorder(PermStyle.line, lineWidth: 1.5))
                } else {
                    Capsule().fill(PermStyle.gradient).shadow(color: PermStyle.g1.opacity(0.26), radius: 14, y: 10)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PermPress(scale: 0.97))
        .disabled(model.foundPeople.isEmpty)
        .accessibilityIdentifier("perm.followAll")
        .accessibilityLabel(done ? "Everyone here is followed" : "Follow all: follow everyone here")
    }

    private func foundRow(_ p: PermPerson, first: Bool) -> some View {
        let on = model.found.isFollowed(p.key)
        let asked = model.requested.contains(p.key)
        return HStack(spacing: 12) {
            PermFace(initial: p.initial, color: p.color, size: 44)
                .anchorPreference(key: PermRowFaceKey.self, value: .center) { [p.key: $0] }
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).font(PermStyle.sans(16, .semibold)).foregroundColor(PermStyle.text).lineLimit(1)
                Text(p.detail).font(PermStyle.mono(11.5)).foregroundColor(PermStyle.text2).lineLimit(1)
            }
            Spacer(minLength: 0)
            PermPill(title: on ? (asked ? PermissionStepsCopy.requested : PermissionStepsCopy.following) : PermissionStepsCopy.follow,
                     look: on ? .on : .plain) {
                Task { await model.toggleFollow(p) }
            }
            .accessibilityLabel((on ? "Following " : "Follow ") + p.name)
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .frame(minHeight: 64)
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(PermStyle.line).frame(height: 1).padding(.leading, 68).padding(.trailing, 12) }
        }
    }

    private var addMoreRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.badge.plus").font(.system(size: 17, weight: .semibold)).foregroundColor(PermStyle.text)
                .frame(width: 44, height: 44).background(Circle().fill(PermStyle.fill))
            VStack(alignment: .leading, spacing: 0) {
                Text(PermissionStepsCopy.addMoreTitle).font(PermStyle.sans(15, .semibold)).foregroundColor(PermStyle.text)
                Text(PermissionStepsCopy.addMoreDetail).font(PermStyle.sans(12.5)).foregroundColor(PermStyle.text2)
            }
            Spacer(minLength: 0)
            PermPill(title: PermissionStepsCopy.addMore) { addingMore = true }
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .frame(minHeight: 64)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(PermStyle.card))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(PermStyle.glassline, lineWidth: 1))
        .padding(.top, 8)
    }

    // The go-to pick

    private var goTo: some View {
        let invitees = model.invitees
        return ZStack(alignment: .topLeading) {
            PermTitle(plain: PermissionStepsCopy.goToTitle.replacingOccurrences(of: " with", with: "\nwith") + " ",
                      emphasis: PermissionStepsCopy.goToTitleEmphasis)
                .permAt(24, 108)
            PermSub(text: PermissionStepsCopy.goToSubtitle).permAt(24, 192)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach(model.gridPeople) { p in goTile(p) }
                someoneElseTile
            }
            .frame(width: 357)
            .permAt(18, 232)
            if invitees.isEmpty {
                (Text(PermissionStepsCopy.goToHonestLead + " ").foregroundColor(PermStyle.text2)
                 + Text(PermissionStepsCopy.goToHonestBold).fontWeight(.semibold).foregroundColor(PermStyle.text)
                 + Text(" " + PermissionStepsCopy.goToHonestTail).foregroundColor(PermStyle.text2))
                    .font(PermStyle.sans(13)).lineSpacing(19 - 13 * 1.2)
                    .frame(width: 345, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .backdropScrim()
                    .permAt(24, 552)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text(PermissionStepsCopy.goToInviteHeader).font(PermStyle.mono(11.5)).foregroundColor(PermStyle.text2)
                        .padding(.horizontal, 12).padding(.bottom, 4)
                    // Two rows fit; three to five scroll (they were cut off, with no way to Send).
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(invitees.enumerated()), id: \.element.id) { i, p in inviteRow(p, first: i == 0) }
                        }
                    }
                }
                .frame(width: 369, height: 168, alignment: .topLeading)
                .clipped()
                .permAt(12, 540)
            }
            PermCTA(title: model.pick.buttonTitle, look: model.pick.canFinish ? .gradient : .disabled,
                    identifier: "perm.next") {
                Task { await model.finishGoTo(reduceMotion: still) }
            }
            .accessibilityAddTraits(model.pick.canFinish ? [] : .isStaticText)
            .permAt(24, 716)
            PermLater(title: PermissionStepsCopy.goToSkip) { model.skipGoTo() }.permAt(24, 782)
        }
    }

    private func goTile(_ p: PermPerson) -> some View {
        let position = model.pick.position(of: p.key)
        let on = position != nil
        return Button { model.togglePick(p) } label: {
            VStack(spacing: 7) {
                PermFace(initial: p.initial, color: p.color, size: 58, look: on ? .picked : .plain)
                    .saturation(on ? 1 : 0.75)
                    .scaleEffect(on ? 1.06 : 1)
                Text(p.firstName).font(PermStyle.sans(13.5, .semibold)).foregroundColor(PermStyle.text).lineLimit(1)
            }
            .padding(.top, 6)
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96, alignment: .top)
            .overlay(alignment: .top) {
                Text(position.map(String.init) ?? "")
                    .font(PermStyle.mono(12, .medium)).foregroundColor(PermStyle.ink)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(PermStyle.gradient))
                    .background(Circle().fill(PermStyle.bg).padding(-2))
                    .scaleEffect(on ? 1 : 0)
                    .offset(x: 16 + 12)
            }
            .animation(reduceMotion ? nil : PermStyle.spring, value: on)
            .contentShape(Rectangle())
        }
        .buttonStyle(PermPress(scale: 0.96))
        .accessibilityLabel(p.name + (p.isOnLore ? "" : ", not on Lore yet") + (on ? ", picked" : ""))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var someoneElseTile: some View {
        Button { searching = true } label: {
            VStack(spacing: 7) {
                PermFace(initial: "", size: 58, look: .ghost, symbol: "magnifyingglass")
                Text(PermissionStepsCopy.goToSomeoneElse).font(PermStyle.sans(13.5, .semibold)).foregroundColor(PermStyle.text)
            }
            .padding(.top, 6)
            .frame(maxWidth: .infinity, minHeight: 96, maxHeight: 96, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(PermPress(scale: 0.96))
        .accessibilityLabel(PermissionStepsCopy.goToSearch)
    }

    private func inviteRow(_ p: PermPerson, first: Bool) -> some View {
        let done = model.sent.contains(p.key)
        return HStack(spacing: 12) {
            PermFace(initial: p.initial, color: p.color, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).font(PermStyle.sans(16, .semibold)).foregroundColor(PermStyle.text).lineLimit(1)
                Text(PermissionStepsCopy.goToInviteDetail).font(PermStyle.mono(11.5)).foregroundColor(PermStyle.text2)
            }
            Spacer(minLength: 0)
            PermPill(title: done ? PermissionStepsCopy.sent : PermissionStepsCopy.send, look: done ? .on : .gradient,
                     minWidth: 76) { sendInvite(p) }
            .accessibilityLabel(done ? "Sent to \(p.name)" : "Send \(p.name) a night")
        }
        .padding(.leading, 12).padding(.trailing, 6)
        .frame(minHeight: 64)
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(PermStyle.line).frame(height: 1).padding(.leading, 68).padding(.trailing, 12) }
        }
    }

    private func sendInvite(_ p: PermPerson) {
        guard !model.sent.contains(p.key) else { model.show("Already sent to \(p.firstName)"); return }
        guard !drafting else { return }
        drafting = true
        let screen = model.screen
        Task {
            let written = await model.draft(for: p)
            drafting = false
            // Moved on to the next step meanwhile: nothing opens over it.
            guard let d = written, model.screen == screen else { return }
            if MessageComposer.canSendText {
                draft = d
            } else {
                shareText = PermShareText(text: d.message)
            }
        }
    }

    private func allowNotifications() {
        Task {
            await PushManager.shared.requestPermission()
            model.notificationsAnswered(granted: Self.allowed(PushManager.shared.status))
        }
    }

    private static func allowed(_ s: UNAuthorizationStatus?) -> Bool {
        s == .authorized || s == .provisional || s == .ephemeral
    }

    /// Back from Settings after "I changed my mind".
    private func returned() async {
        guard model.awaitingSettings else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        await model.returnedFromSettings(notificationsAllowed: Self.allowed(settings.authorizationStatus))
    }

    // MARK: 5 · Your places

    private var places: some View {
        ZStack(alignment: .topLeading) {
            PermTitle(plain: PermissionStepsCopy.placesTitle + "\n", emphasis: PermissionStepsCopy.placesTitleEmphasis)
                .permAt(24, 108)
            PermSub(text: PermissionStepsCopy.placesSubtitle).permAt(24, 192)
            PermMapCard(dropped: dropped, labeled: labeled, skyShown: skyShown).permAt(20, 222)
            PermBullets(rows: [("mappin", PermissionStepsCopy.whileUsingTitle, PermissionStepsCopy.whileUsingDetail),
                               ("moon", PermissionStepsCopy.alwaysTitle, PermissionStepsCopy.alwaysDetail)])
                .permAt(24, 520)
            PermTrust(symbol: "lock", iconSize: 16, lead: PermissionStepsCopy.placesTrust).permAt(24, 664)
            PermCTA(title: PermissionStepsCopy.placesAction, look: model.awaitingLocation ? .disabled : .gradient) {
                model.turnOnLocation(asked: LocationManager.shared.requestForFirstRun())
            }
            .permAt(24, 716)
        }
    }

    /// Without location, or without motion: the map with nothing on it, and what you'd go without.
    private func withoutPlaces(title: String, sub: String, symbols: [String],
                               rows: [(title: String, detail: String)]) -> some View {
        ZStack(alignment: .topLeading) {
            PermTitle(plain: title).permAt(24, 108)
            PermSub(text: sub).permAt(24, 156)
            PermMapCard(dropped: [], labeled: [], skyShown: false).permAt(20, 196)
            PermBullets(rows: Self.bullets(symbols, rows)).permAt(24, 520)
            changedMindButtons
        }
    }

    static func bullets(_ symbols: [String], _ rows: [(title: String, detail: String)]) -> [(symbol: String, title: String, detail: String)] {
        zip(symbols, rows).map { (symbol: $0, title: $1.title, detail: $1.detail) }
    }

    static let placesLaterSymbols = ["moon", "mappin"]
    static let motionSymbols = ["figure.walk", "lock"]
    static let motionLaterSymbols = ["car"]

    private var motion: some View {
        ZStack(alignment: .topLeading) {
            PermTitle(plain: PermissionStepsCopy.motionTitle + "\n", emphasis: PermissionStepsCopy.motionTitleEmphasis)
                .permAt(24, 108)
            PermSub(text: PermissionStepsCopy.motionSubtitle).permAt(24, 192)
            PermMapCard(dropped: [0, 1, 2], labeled: [0, 1, 2], skyShown: false).permAt(20, 222)
            PermBullets(rows: Self.bullets(Self.motionSymbols, PermissionStepsCopy.motionRows)).permAt(24, 520)
            PermCTA(title: PermissionStepsCopy.motionAction, look: model.busy ? .disabled : .gradient) {
                Task { await model.turnOnMotion() }
            }
            .permAt(24, 716)
        }
    }

    // MARK: 6 · The morning after

    private var notify: some View {
        ZStack(alignment: .topLeading) {
            PermTitle(plain: PermissionStepsCopy.notifyTitle + " ", emphasis: PermissionStepsCopy.notifyTitleEmphasis).permAt(24, 108)
            PermSub(text: PermissionStepsCopy.notifySubtitle).permAt(24, 152)
            PermLockPreview(pushShown: pushShown, alsoShown: alsoShown).permAt(20, 182)
            PermBullets(rows: [("sun.max", PermissionStepsCopy.lateMorningTitle, PermissionStepsCopy.lateMorningDetail),
                               ("person.2", PermissionStepsCopy.friendsTitle, PermissionStepsCopy.friendsDetail)])
                .permAt(24, 566)
            PermCTA(title: PermissionStepsCopy.notifyAction) { allowNotifications() }
            .permAt(24, 716)
        }
    }

    private func notifyDone(on: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            PermTitle(plain: on ? PermissionStepsCopy.notifyOnTitle : PermissionStepsCopy.notifyOffTitle).permAt(24, 108)
            PermSub(text: on ? PermissionStepsCopy.notifyOnSubtitle : PermissionStepsCopy.notifyOffSubtitle).permAt(24, 152)
            PermLockPreview(pushShown: pushShown, alsoShown: on, empty: !on, ok: on).permAt(20, 182)
            PermBullets(rows: [(on ? "bell.slash" : "bell",
                                on ? PermissionStepsCopy.tooMuchTitle : PermissionStepsCopy.settingsTitle,
                                PermissionStepsCopy.settingsDetail)])
                .permAt(24, 566)
            if on {
                PermCTA(title: model.lastAction, identifier: "perm.next") { model.send(.next) }.permAt(24, 716)
            } else {
                changedMindButtons
            }
        }
    }
}

// MARK: - Larger text sizes

/// Steps 4 to 6 as one scrolling page each, at any text size over the default: the same words,
/// buttons and actions as the canvas, with type that grows. Up to the accessibility sizes the
/// drawings are there too, scaled to the page, and the buttons sit under it. At the accessibility
/// sizes the drawings are left out and the buttons come after the words, so nothing is covered.
extension PermissionStepsView {
    private var pinsButtons: Bool { !typeSize.isAccessibilitySize }

    private var largeText: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let step = model.screen.step { largeTopBar(step) }
            largeScroll
            if pinsButtons {
                VStack(spacing: 4) { largeButtons }
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 8)
            }
        }
        .background { largeBackdrop }
    }

    private var largeScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                largeScreen
                if !pinsButtons { largeButtons }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Each screen starts at its top.
        .id(screenKey)
        .overlay(alignment: .bottom) {
            if let toast = model.toast { largeToast(toast) }
        }
    }

    private var largeBackdrop: some View {
        OnboardingBackdrop(state: model.backdrop).ignoresSafeArea()
    }

    private func largeTopBar(_ step: PermissionStep) -> some View {
        ZStack {
            PermDots(step: step)
            HStack {
                largeBack
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 16)
    }

    private var largeBack: some View {
        Button { if !model.back() { onBack() } } label: {
            Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold))
                .foregroundColor(PermStyle.text)
                .frame(width: 44, height: 44).background(Circle().fill(PermStyle.fill))
        }
        .buttonStyle(PermPress(scale: 0.92))
        .accessibilityLabel("Back")
    }

    private func largeToast(_ text: String) -> some View {
        Text(text).font(.system(.footnote, weight: .semibold)).foregroundColor(PermStyle.text)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 10).padding(.horizontal, 16)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(20)
            .accessibilityAddTraits(.updatesFrequently)
    }

    @ViewBuilder private var largeScreen: some View {
        switch model.screen {
        case .peoplePrime: largePrime
        case .peopleLater: largeLater
        case .peopleFound: largeFound
        case .peopleGoTo: largeGoTo
        case .placesPrime: largePlaces
        case .placesLater:
            largeRows(PermLargeHeader(title: PermissionStepsCopy.placesLaterTitle, sub: PermissionStepsCopy.placesLaterSubtitle),
                      Self.placesLaterSymbols, PermissionStepsCopy.placesLaterRows)
        case .motionPrime:
            largeRows(PermLargeHeader(title: PermissionStepsCopy.motionTitle, emphasis: PermissionStepsCopy.motionTitleEmphasis,
                                      sub: PermissionStepsCopy.motionSubtitle),
                      Self.motionSymbols, PermissionStepsCopy.motionRows)
        case .motionLater:
            largeRows(PermLargeHeader(title: PermissionStepsCopy.motionLaterTitle, sub: PermissionStepsCopy.motionLaterSubtitle),
                      Self.motionLaterSymbols, PermissionStepsCopy.motionLaterRows)
        case .notifyPrime: largeNotify
        case .notifyDone(let on): largeNotifyDone(on: on)
        case .finished: EmptyView()
        }
    }

    /// The screen's buttons, main one first.
    @ViewBuilder private var largeButtons: some View {
        switch model.screen {
        case .peoplePrime:
            PermLargeButton(title: PermissionStepsCopy.peopleAction, disabled: model.busy) {
                Task { await model.findMyPeople() }
            }
            if model.matchFailed {
                PermLargeQuietButton(title: PermissionStepsCopy.goOnWithout) { model.goOnWithoutMatches() }
            }
        case .peopleLater, .placesLater, .motionLater, .notifyDone(on: false):
            PermLargeButton(title: PermissionStepsCopy.changedMind, identifier: "perm.changedMind") { changeMind() }
            PermLargeQuietButton(title: PermissionStepsCopy.goOnWithout) { model.send(.next) }
        case .motionPrime:
            PermLargeButton(title: PermissionStepsCopy.motionAction, disabled: model.busy) {
                Task { await model.turnOnMotion() }
            }
        case .peopleFound:
            PermLargeButton(title: PermissionStepsCopy.next, identifier: "perm.next") { model.send(.next) }
        case .peopleGoTo:
            PermLargeButton(title: model.pick.buttonTitle, identifier: "perm.next", disabled: !model.pick.canFinish) {
                Task { await model.finishGoTo(reduceMotion: still) }
            }
            PermLargeQuietButton(title: PermissionStepsCopy.goToSkip) { model.skipGoTo() }
        case .placesPrime:
            PermLargeButton(title: PermissionStepsCopy.placesAction, disabled: model.awaitingLocation) {
                model.turnOnLocation(asked: LocationManager.shared.requestForFirstRun())
            }
        case .notifyPrime:
            PermLargeButton(title: PermissionStepsCopy.notifyAction) { allowNotifications() }
        case .notifyDone:
            PermLargeButton(title: model.lastAction, identifier: "perm.next") { model.send(.next) }
        case .finished:
            EmptyView()
        }
    }

    /// A drawing on the page, while the text size leaves room for one.
    @ViewBuilder private func largeDrawing<Drawing: View>(_ width: CGFloat, _ height: CGFloat,
                                                          @ViewBuilder _ drawing: () -> Drawing) -> some View {
        if Self.showsDrawings(typeSize) {
            PermFitted(size: CGSize(width: width, height: height), content: drawing())
        }
    }

    @ViewBuilder private var largePrime: some View {
        PermLargeHeader(title: PermissionStepsCopy.peopleTitle, emphasis: PermissionStepsCopy.peopleTitleEmphasis,
                        sub: PermissionStepsCopy.peopleSubtitle)
        largeDrawing(393, 380) { primeOrbit }
        PermLargeLine(symbol: "lock", text: [PermissionStepsCopy.privacyLead, PermissionStepsCopy.privacyBold,
                                             PermissionStepsCopy.privacyDetail].joined(separator: " "))
        PermPrivacyLink(font: .system(.body))
    }

    @ViewBuilder private var largeLater: some View {
        PermLargeHeader(title: PermissionStepsCopy.laterTitle, sub: PermissionStepsCopy.laterSubtitle)
        largeDrawing(393, 380) { laterOrbit }
        PermLargeLine(symbol: "person.2", text: [PermissionStepsCopy.laterLead, PermissionStepsCopy.laterBold,
                                                 PermissionStepsCopy.laterTail].joined(separator: " "))
    }

    @ViewBuilder private var largeFound: some View {
        let done = model.found.allFollowed
        PermLargeHeader(title: PermissionStepsCopy.foundTitle,
                        sub: model.limited ? PermissionStepsCopy.foundSubtitleLimited : PermissionStepsCopy.foundSubtitle)
        largeDrawing(393, 120) { foundOrbit }
        PermLargeButton(title: done ? PermissionStepsCopy.allFollowed : PermissionStepsCopy.followAll,
                        identifier: "perm.followAll", disabled: model.foundPeople.isEmpty) {
            Task { await model.followAll(reduceMotion: still) }
        }
        .accessibilityLabel(done ? "Everyone here is followed" : "Follow all: follow everyone here")
        ForEach(model.foundPeople) { p in largeFoundRow(p) }
        if model.foundPeople.isEmpty {
            PermLargeLine(symbol: "person.2", text: PermissionStepsCopy.foundNone)
        }
        if model.limited {
            PermLargeLine(symbol: "person.badge.plus",
                          text: PermissionStepsCopy.addMoreTitle + ". " + PermissionStepsCopy.addMoreDetail)
            PermLargeQuietButton(title: PermissionStepsCopy.addMore, identifier: "perm.addMore") { addingMore = true }
        }
    }

    private func largeFoundRow(_ p: PermPerson) -> some View {
        let on = model.found.isFollowed(p.key)
        let asked = model.requested.contains(p.key)
        let title = on ? (asked ? PermissionStepsCopy.requested : PermissionStepsCopy.following) : PermissionStepsCopy.follow
        return PermLargePerson(person: p, detail: p.detail, button: title,
                               spoken: (on ? "Following " : "Follow ") + p.name, on: on) {
            Task { await model.toggleFollow(p) }
        }
    }

    @ViewBuilder private var largeGoTo: some View {
        let invitees = model.invitees
        PermLargeHeader(title: PermissionStepsCopy.goToTitle, emphasis: PermissionStepsCopy.goToTitleEmphasis,
                        sub: PermissionStepsCopy.goToSubtitle)
        ForEach(model.gridPeople) { p in largePickRow(p) }
        PermLargeQuietButton(title: PermissionStepsCopy.goToSomeoneElse, identifier: "perm.someoneElse") {
            searching = true
        }
        if invitees.isEmpty {
            PermLargeLine(symbol: "lock", text: [PermissionStepsCopy.goToHonestLead, PermissionStepsCopy.goToHonestBold,
                                                 PermissionStepsCopy.goToHonestTail].joined(separator: " "))
        } else {
            Text(PermissionStepsCopy.goToInviteHeader).font(.system(.footnote, design: .monospaced))
                .foregroundColor(PermStyle.text2)
                .backdropScrim()
            ForEach(invitees) { p in largeInviteRow(p) }
        }
    }

    private func largePickRow(_ p: PermPerson) -> some View {
        let position = model.pick.position(of: p.key)
        let on = position != nil
        let spoken = p.name + (p.isOnLore ? "" : ", not on Lore yet") + (on ? ", picked" : "")
        return Button { model.togglePick(p) } label: {
            HStack(spacing: 12) {
                PermFace(initial: p.initial, color: p.color, size: 44, look: on ? .picked : .plain)
                Text(p.name).font(.system(.body, weight: .semibold)).foregroundColor(PermStyle.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .backdropScrim()
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(.title3)).foregroundColor(on ? PermStyle.check : PermStyle.text2)
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(PermPress(scale: 0.98))
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func largeInviteRow(_ p: PermPerson) -> some View {
        let done = model.sent.contains(p.key)
        return PermLargePerson(person: p, detail: PermissionStepsCopy.goToInviteDetail,
                               button: done ? PermissionStepsCopy.sent : PermissionStepsCopy.send,
                               spoken: done ? "Sent to \(p.name)" : "Send \(p.name) a night", on: done) {
            sendInvite(p)
        }
    }

    @ViewBuilder private var largePlaces: some View {
        PermLargeHeader(title: PermissionStepsCopy.placesTitle, emphasis: PermissionStepsCopy.placesTitleEmphasis,
                        sub: PermissionStepsCopy.placesSubtitle)
        largeDrawing(PermMapCard.size.width, PermMapCard.size.height) {
            PermMapCard(dropped: dropped, labeled: labeled, skyShown: skyShown)
        }
        PermLargeLine(symbol: "mappin",
                      text: PermissionStepsCopy.whileUsingTitle + ". " + PermissionStepsCopy.whileUsingDetail)
        PermLargeLine(symbol: "moon", text: PermissionStepsCopy.alwaysTitle + ". " + PermissionStepsCopy.alwaysDetail)
        PermLargeLine(symbol: "lock", text: PermissionStepsCopy.placesTrust)
    }

    @ViewBuilder private func largeRows(_ header: PermLargeHeader, _ symbols: [String],
                                        _ rows: [(title: String, detail: String)]) -> some View {
        header
        ForEach(Array(zip(symbols, rows).enumerated()), id: \.offset) { _, row in
            PermLargeLine(symbol: row.0, text: row.1.title + ". " + row.1.detail)
        }
    }

    @ViewBuilder private var largeNotify: some View {
        PermLargeHeader(title: PermissionStepsCopy.notifyTitle, emphasis: PermissionStepsCopy.notifyTitleEmphasis,
                        sub: PermissionStepsCopy.notifySubtitle)
        largeDrawing(353, 340) { PermLockPreview(pushShown: pushShown, alsoShown: alsoShown) }
        PermLargeLine(symbol: "sun.max",
                      text: PermissionStepsCopy.lateMorningTitle + ". " + PermissionStepsCopy.lateMorningDetail)
        PermLargeLine(symbol: "person.2",
                      text: PermissionStepsCopy.friendsTitle + ". " + PermissionStepsCopy.friendsDetail)
    }

    @ViewBuilder private func largeNotifyDone(on: Bool) -> some View {
        PermLargeHeader(title: on ? PermissionStepsCopy.notifyOnTitle : PermissionStepsCopy.notifyOffTitle,
                        sub: on ? PermissionStepsCopy.notifyOnSubtitle : PermissionStepsCopy.notifyOffSubtitle)
        largeDrawing(353, 340) { PermLockPreview(pushShown: pushShown, alsoShown: on, empty: !on, ok: on) }
        PermLargeLine(symbol: on ? "bell.slash" : "bell",
                      text: (on ? PermissionStepsCopy.tooMuchTitle : PermissionStepsCopy.settingsTitle) + ". "
                            + PermissionStepsCopy.settingsDetail)
    }
}

/// A drawing made at a fixed size, scaled down to fit the page (never up), in the middle.
private struct PermFitted<Content: View>: View {
    let size: CGSize
    let content: Content

    var body: some View {
        Color.clear
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .frame(maxWidth: size.width)
            .overlay(alignment: .topLeading) {
                GeometryReader { geo in
                    content
                        .frame(width: size.width, height: size.height, alignment: .topLeading)
                        .scaleEffect(geo.size.width / size.width, anchor: .topLeading)
                }
            }
            .frame(maxWidth: .infinity)
    }
}

private struct PermLargeHeader: View {
    let title: String
    var emphasis: String? = nil
    let sub: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    private var words: Text {
        let plain = Text(title).foregroundColor(PermStyle.text)
        guard let emphasis else { return plain }
        return plain + Text(" " + emphasis).italic().foregroundStyle(PermStyle.headlineGradient(scheme))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            words
                // The canvas's headline is a large title; the accessibility sizes start from less.
                .font(.system(typeSize.isAccessibilitySize ? .title : .largeTitle, design: .serif, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(sub).font(.system(.body)).foregroundColor(PermStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .backdropScrim()
    }
}

/// An icon by its line. At the accessibility sizes it's over the line, so the words get the full
/// width.
private struct PermLargeLine: View {
    let symbol: String
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    private var layout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
    }

    var body: some View {
        layout {
            Image(systemName: symbol).font(.system(.title3, weight: .semibold)).foregroundColor(PermStyle.text)
                .accessibilityHidden(true)
            Text(text).font(.system(.body)).foregroundColor(PermStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .backdropScrim()
    }
}

/// The gradient button, as tall as its words.
private struct PermLargeButton: View {
    let title: String
    var identifier = "perm.cta"
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(.headline)).foregroundColor(disabled ? PermStyle.text2 : PermStyle.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 58)
                .background {
                    RoundedRectangle(cornerRadius: 29, style: .continuous)
                        .fill(disabled ? AnyShapeStyle(PermStyle.fill) : AnyShapeStyle(PermStyle.gradient))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PermPress(scale: 0.97))
        .disabled(disabled)
        .accessibilityIdentifier(identifier)
    }
}

/// "Not now" and the other quiet buttons.
private struct PermLargeQuietButton: View {
    let title: String
    var identifier = "perm.notNow"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(.body, weight: .semibold)).foregroundColor(PermStyle.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PermPress(scale: 1))
        .accessibilityIdentifier(identifier)
    }
}

/// A person: face, name and line, then their button beside them, or under them at the
/// accessibility sizes.
private struct PermLargePerson: View {
    let person: PermPerson
    let detail: String
    let button: String
    let spoken: String
    let on: Bool
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                face
                words
                pill
            }
        } else {
            HStack(spacing: 12) {
                face
                words
                Spacer(minLength: 0)
                pill.layoutPriority(1)
            }
        }
    }

    private var face: some View { PermFace(initial: person.initial, color: person.color, size: 44) }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(person.name).font(.system(.body, weight: .semibold)).foregroundColor(PermStyle.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail).font(.system(.footnote, design: .monospaced)).foregroundColor(PermStyle.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .backdropScrim()
    }

    private var pill: some View {
        PermPillLarge(title: button, on: on, action: action)
            .accessibilityLabel(spoken)
    }
}

private struct PermPillLarge: View {
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(.body, weight: .bold)).foregroundColor(PermStyle.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18).padding(.vertical, 8)
                .frame(minHeight: 44)
                .background(Capsule().fill(on ? Color.clear : PermStyle.fill))
                .overlay(Capsule().strokeBorder(on ? PermStyle.line : Color.clear, lineWidth: 1.5))
                .contentShape(Capsule())
        }
        .buttonStyle(PermPress(scale: 0.95))
    }
}

/// Text for the share sheet where the phone can't text (the Simulator).
struct PermShareText: Identifiable {
    let id = UUID()
    let text: String
}

/// iOS 18's Add more (Apple's contactAccessPicker): only the contacts Lore can't see yet.
private struct PermAddMorePicker: ViewModifier {
    @Binding var isPresented: Bool
    let onDone: () -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.contactAccessPicker(isPresented: $isPresented) { _ in onDone() }
        } else {
            content
        }
    }
}

/// Someone else: a search of every contact Lore can see, for the go-to pick.
private struct PermContactSearch: View {
    let people: [PermPerson]
    let onPick: (PermPerson) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var shown: [PermPerson] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return people }
        return people.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List(shown) { p in
                Button { onPick(p) } label: {
                    HStack(spacing: 12) {
                        PermFace(initial: p.initial, color: p.color, size: 36)
                        Text(p.name).font(.system(.callout, weight: .semibold)).foregroundColor(PermStyle.text)
                    }
                }
            }
            .searchable(text: $query, prompt: PermissionStepsCopy.goToSearch)
            .navigationTitle(PermissionStepsCopy.goToSomeoneElse)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

#if DEBUG
// MARK: - PR screenshots

/// Every screen of steps 4 to 6 for the screenshot harness (`perm-…`, `-dark` for dark), on
/// made-up contacts and a stand-in server: no address book, no network, nothing asked. Drawn at
/// each screen's final frame.
struct PermissionStepsShot: View {
    static let bases = ["perm-people", "perm-people-later", "perm-people-found", "perm-people-all",
                        "perm-people-limited", "perm-people-goto", "perm-people-goto-picked",
                        "perm-places", "perm-places-later", "perm-motion", "perm-motion-later",
                        "perm-notify", "perm-notify-on", "perm-notify-off"]
    static let screens = bases + bases.map { $0 + "-dark" }

    let name: String
    @StateObject private var model: PermissionStepsModel

    init(name: String) {
        self.name = name
        let base = name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name
        _model = StateObject(wrappedValue: Self.model(for: base))
    }

    static let people: [(String, String, String?, String)] = [
        ("Ava Brooks", "ava.b", "0de00000-0000-4000-8000-0000000000e1", "+15552010101"),
        ("Ben Wilson", "ben", "0de00000-0000-4000-8000-0000000000e2", "+15552010102"),
        ("Sam Park", "sam.k", "0de00000-0000-4000-8000-0000000000e3", "+15552010103"),
        ("Jake Moreno", "jake", "0de00000-0000-4000-8000-0000000000e4", "+15552010104"),
        ("Nina Hale", "nina", "0de00000-0000-4000-8000-0000000000e5", "+15552010105"),
        ("Dana Cole", "", nil, "+15552010106"),
        ("Omar Haddad", "", nil, "+15552010107"),
        ("Jules Grant", "", nil, "+15552010108"),
    ]

    static func model(for base: String) -> PermissionStepsModel {
        var s = PermissionStepsServices()
        let limited = base == "perm-people-limited"
        let shown = limited ? Array(people.prefix(3)) : people
        s.contactsStatus = { limited ? .limited : .granted }
        s.requestContacts = { true }
        s.fetchContacts = {
            shown.map { DeviceContact(id: "card-\($0.0)", name: $0.0, phone: $0.3, allPhones: [$0.3]) }
        }
        s.matchHashes = { _ in
            shown.compactMap { p in
                p.2.map { SBProfile(id: $0, username: p.1, phone: nil, displayName: p.0, bio: nil, avatarUrl: nil,
                                    tasteTags: nil, inviteCode: nil,
                                    matchedHash: PhoneHash.sha256Hex(p.3)) }
            }
        }
        s.followingAmong = { _ in base == "perm-people-all" ? Set(shown.compactMap { $0.2 }) : [] }
        s.follow = { _ in .following }
        s.unfollow = { _ in true }
        s.cancelRequest = { _ in true }
        s.inviteCode = { "MAYA2345" }
        let flow = PermissionStepsFlow(contacts: .notAsked, location: .notAsked, motion: .notAsked, notifications: .notAsked)
        let m = PermissionStepsModel(flow: flow, services: s)
        m.userId = { nil }
        return m
    }

    var body: some View {
        PermissionStepsView(model: model, myName: "noah", animates: false)
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
            .task { await arrange() }
    }

    private func arrange() async {
        let base = name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name
        switch base {
        case "perm-people-later":
            refuseContacts()
        case "perm-people-found", "perm-people-all", "perm-people-limited":
            await model.findMyPeople()
        case "perm-people-goto", "perm-people-goto-picked":
            await model.findMyPeople()
            model.send(.next)
            if base == "perm-people-goto-picked" {
                for key in ["0de00000-0000-4000-8000-0000000000e1", "0de00000-0000-4000-8000-0000000000e2",
                            "0de00000-0000-4000-8000-0000000000e3"] {
                    if let p = model.gridPeople.first(where: { $0.key == key }) { model.togglePick(p) }
                }
                if let dana = model.gridPeople.first(where: { $0.name == "Dana Cole" }) { model.togglePick(dana) }
            }
        case "perm-places":
            refuseContacts(); model.send(.next)
        case "perm-places-later":
            refuseContacts(); model.send(.next); model.send(.locationAnswered(granted: false))
        case "perm-motion":
            refuseContacts(); model.send(.next); model.send(.locationAnswered(granted: true))
        case "perm-motion-later":
            refuseContacts(); model.send(.next); model.send(.locationAnswered(granted: true))
            model.send(.motionAnswered(granted: false))
        case "perm-notify", "perm-notify-on", "perm-notify-off":
            refuseContacts(); model.send(.next); model.send(.locationAnswered(granted: true))
            model.send(.motionAnswered(granted: true))
            if base == "perm-notify-on" { model.send(.notificationsAnswered(granted: true)) }
            if base == "perm-notify-off" { model.send(.notificationsAnswered(granted: false)) }
        default:
            break
        }
    }

    private func refuseContacts() { model.send(.contactsAnswered(.denied, onLore: 0, contacts: 0)) }
}
#endif
