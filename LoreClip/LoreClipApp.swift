import SwiftUI
import StoreKit
import UIKit
import LoreCore
#if canImport(DeclaredAgeRange)
import DeclaredAgeRange
#endif

/// Lore's App Clip (docs/app-clip.md): a friend's night opens straight from a link, they say which
/// one they are (or ask to be added), add a gut take, and Lore is offered once, at the end.
///
/// iOS hands the clip its link as a browsing-web user activity (the App Clip card, a Safari banner or
/// Messages). Debug builds also take `-LoreShotScreen clip-…` for screenshots (ClipShots).
@main
struct LoreClipApp: App {
    @StateObject private var model = ClipModel()

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let shot = ClipShots.screen {
                ClipRoot(model: ClipShots.model(for: shot), presentsOverlay: false)
                    .environment(\.clipPhotoOverride, ClipShots.photo)
                    .preferredColorScheme(shot.hasSuffix("-light") ? .light : .dark)
            } else {
                root
            }
            #else
            root
            #endif
        }
    }

    private var root: some View {
        ClipRoot(model: model, presentsOverlay: true)
            .progressViewStyle(ClipRouteStyle())
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                guard let url = activity.webpageURL else { return }
                Task { await model.open(url) }
            }
            .onOpenURL { url in Task { await model.open(url) } }
    }
}

struct ClipRoot: View {
    @ObservedObject var model: ClipModel
    let presentsOverlay: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            ClipStyle.background.ignoresSafeArea()
            screen
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                                   removal: .opacity))
        }
        .animation(.easeOut(duration: 0.3), value: model.step)
        // Only the buttons answer (Cancel is one). SwiftUI also writes `false` here as the alert
        // closes, and a cancel from that could beat the tap, or land on the next question.
        .alert(alertTitle, isPresented: Binding(get: { model.ageDialog != nil }, set: { _ in })) {
            if model.ageDialog == .askAgain {
                Button(AgeGate.shareAction) { model.answerAge(.shareAgeRange) }
            }
            Button(AgeGate.confirmAction) { model.answerAge(.confirmAdult) }
            Button(AgeGate.cancelAction, role: .cancel) { model.answerAge(.cancel) }
        } message: {
            Text(model.ageDialog == .askAgain ? AgeGate.askAgainMessage : AgeGate.confirmMessage)
        }
        .alert(model.problem ?? "", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK", role: .cancel) { model.problem = nil }
        }
        .onChange(of: model.offerFullApp) { _, offer in
            // "Get the full app": once, after the take is saved or on a plain invite. Never mid-task.
            guard offer, presentsOverlay else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 700_000_000)
                ClipOverlay.present()
            }
        }
    }

    private var alertTitle: String {
        model.ageDialog == .askAgain ? AgeGate.askAgainTitle : AgeGate.confirmTitle
    }

    @ViewBuilder private var screen: some View {
        switch model.step {
        case .waiting:
            ClipMessageScreen(title: "Lore", detail: "Open a night a friend shared with you to say how it was.")
        case .loading:
            ProgressView().progressViewStyle(ClipRouteStyle(size: .page, inTint: false))
        case .unavailable:
            ClipMessageScreen(title: "Lore", detail: ClipCopy.unavailable, onGetApp: { ClipOverlay.present() })
        case let .invite(invite):
            ClipMessageScreen(title: ClipCopy.inviteTitle(from: invite.username), detail: ClipCopy.inviteDetail,
                              onGetApp: { ClipOverlay.present() })
        case .offline:
            ClipMessageScreen(title: "Lore", detail: ClipCopy.loadFailed, onRetry: { Task { await model.retry() } })
        case .night:
            if let night = model.night, let link = model.link {
                // Another night's screen starts over: its scroll and sky were the last one's.
                if model.isInvite {
                    ClipInviteNightScreen(model: model, night: night, link: link)
                        .id(link.nightId ?? link.claimToken)
                } else {
                    ClipNightScreen(model: model, night: night, kind: link.kind)
                        .id(link.nightId ?? link.claimToken)
                }
            }
        case .whichOne:
            if let night = model.night, let link = model.link {
                ClipWhichOneScreen(model: model, night: night, link: link)
            }
        case .take:
            if let night = model.night {
                ClipTakeScreen(model: model, night: night)
            }
        case .name:
            if let night = model.night { ClipNameScreen(model: model, night: night) }
        case .rank:
            if let night = model.night { ClipRankScreen(model: model, night: night) }
        case let .done(result):
            if model.isInvite, let night = model.night {
                ClipInviteEndScreen(night: night, result: result, gut: model.gut)
            } else if let night = model.night, let gut = model.gut {
                ClipEndScreen(night: night, result: result, gut: gut, favorite: model.favorite)
            }
        }
    }
}

/// "Get the full app": the system's App Clip overlay.
enum ClipOverlay {
    @MainActor static func present() {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return }
        let overlay = SKOverlay(configuration: SKOverlay.AppClipConfiguration(position: .bottom))
        overlay.present(in: scene)
    }
}

/// Apple's Declared Age Range, as the app's sign-up asks it (AgeGateModel.askSystem in LoginView).
enum ClipAgeRange {
    @MainActor static func ask() async -> AgeGateAnswer {
        #if canImport(DeclaredAgeRange)
        if #available(iOS 26.0, *) {
            guard let presenter = topViewController() else { return .unavailable }
            do {
                let response = try await AgeRangeService.shared.requestAgeRange(ageGates: AgeGate.minimumAge, in: presenter)
                switch response {
                case let .sharing(range):
                    return .shared(lowerBound: range.lowerBound, upperBound: range.upperBound)
                case .declinedSharing:
                    return .declined
                @unknown default:
                    return .unavailable
                }
            } catch {
                return .unavailable
            }
        }
        #endif
        return .unavailable
    }

    @MainActor private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = (scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first)?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

#if DEBUG
/// Screenshots of the clip (scripts/ci-screenshots.sh with the clip's app): made-up data from the
/// mockup, no network. `-LoreShotScreen clip-night` and so on; add `-light` for light mode.
enum ClipShots {
    static let screens = ["clip-night", "clip-shared", "clip-who", "clip-ask", "clip-take", "clip-done", "clip-asked",
                          "clip-name", "clip-rank", "clip-invite"]

    static var screen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-LoreShotScreen"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static let nightId = "0de00000-0000-4000-8000-000000000001"
    static let samTag = "aaaa0000-0000-4000-8000-00000000000a"

    static var night: ClipNight {
        ClipNight(id: nightId, title: "WV Holiday Bar Crawl", date: "2026-12-19", area: "West Village", ownerName: "Noah",
                  stops: [.init(name: "Bar Pisellino", timeMinutes: 21 * 60 + 10, latitude: 40.7330, longitude: -74.0033),
                          .init(name: "Employees Only", timeMinutes: 23 * 60 + 5, latitude: 40.7335, longitude: -74.0061),
                          .init(name: "Smalls", timeMinutes: 80, latitude: 40.7344, longitude: -74.0027)],
                  taggedNew: [.init(id: samTag, name: "Sam")], onLore: ["Ava"], claimTagId: samTag, canAsk: true,
                  coverURL: nil)
    }

    @MainActor static func model(for shot: String) -> ClipModel {
        let name = shot.replacingOccurrences(of: "-light", with: "")
        let personal = ClipLink(nightId: nil, claimToken: "0123456789abcdef0123456789abcdef", shareToken: nil,
                                inviteCode: "AB12CD")
        let shared = ClipLink(nightId: nightId, claimToken: nil, shareToken: "fedcba9876543210fedcba9876543210",
                              inviteCode: "AB12CD")
        let m = ClipModel()
        switch name {
        case "clip-invite": m.show(night, link: shared, step: .invite(PlainInvite(code: "AB12CD", username: "noah")),
                                   choice: nil, gut: nil, favorite: nil)
        case "clip-name":
            m.show(night, link: personal, step: .name, choice: .person(samTag), gut: nil, favorite: nil)
            m.name = "Sam"
        case "clip-rank": m.show(night, link: personal, step: .rank, choice: .person(samTag), gut: nil, favorite: nil)
        case "clip-shared": m.show(night, link: shared, step: .night, choice: nil, gut: nil, favorite: nil)
        case "clip-who": m.show(night, link: personal, step: .whichOne, choice: .person(samTag), gut: nil, favorite: nil)
        case "clip-ask": m.show(night, link: shared, step: .whichOne, choice: .ask, gut: nil, favorite: nil)
        case "clip-take": m.show(night, link: personal, step: .take, choice: .person(samTag), gut: .loved, favorite: "Smalls")
        case "clip-done": m.show(night, link: personal, step: .done(.claimed), choice: .person(samTag), gut: .loved,
                                 favorite: "Smalls")
        case "clip-asked": m.show(night, link: shared, step: .done(.asked), choice: .ask, gut: .loved, favorite: "Smalls")
        default: m.show(night, link: personal, step: .night, choice: nil, gut: nil, favorite: nil)
        }
        return m
    }

    /// A warm, out-of-focus bar at night, drawn here: screenshots never carry a real photo.
    static let photo: UIImage = {
        let size = CGSize(width: 600, height: 800)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let cg = ctx.cgContext
            let colors = [UIColor(hex: 0x3A2418).cgColor, UIColor(hex: 0x1A100C).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            var x: UInt64 = 0x2545_F491_4F6C_DD1D
            func next() -> CGFloat {
                x ^= x << 13; x ^= x >> 7; x ^= x << 17
                return CGFloat(x % 10_000) / 10_000
            }
            let warm: [UInt32] = [0xFFC27A, 0xFFE2A8, 0xF79C5B, 0xFFD39A, 0xE8B4FF, 0xFF9FB8]
            for _ in 0..<70 {
                let r = 8 + next() * 46
                let p = CGPoint(x: next() * size.width, y: next() * size.height * 0.75)
                cg.setFillColor(UIColor(hex: warm[Int(next() * CGFloat(warm.count)) % warm.count]).withAlphaComponent(0.10 + next() * 0.28).cgColor)
                cg.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            }
        }
    }()
}
#endif
