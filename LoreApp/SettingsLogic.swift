import LoreCore
import StoreKit
import SwiftUI
import UIKit
import UserNotifications

// The small decisions behind the Settings screen, kept out of the view so tests can cover
// them: which appearance to use, what the notifications row says, and the About values.

// MARK: - Appearance

/// Light, Dark, or Match system. Stored with `@AppStorage(AppearancePreference.storageKey)`
/// and applied to the whole app at the root of the WindowGroup. The facelift is dark first:
/// with nothing chosen the app is Dark (it was Match system); Light and Match system stay.
enum AppearancePreference: String, CaseIterable, Identifiable {
    case light
    case dark
    case system

    static let storageKey = "settings.appearance"
    static let defaultValue: AppearancePreference = .dark

    /// A missing or unknown stored value means the default, Dark.
    init(stored raw: String?) {
        self = raw.flatMap(AppearancePreference.init(rawValue:)) ?? .defaultValue
    }

    var id: String { rawValue }

    var label: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "Match system"
        }
    }

    /// For `.preferredColorScheme`. Nil follows the phone's setting.
    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    /// The same choice for UIKit windows.
    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return .unspecified
        }
    }

    /// Sets every window of the app to this choice. `.preferredColorScheme(nil)` doesn't
    /// always hand a window back to the system setting after Light or Dark was chosen, so
    /// the windows are set directly as well; sheets and alerts follow their window.
    @MainActor
    func applyToWindows() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = interfaceStyle
            }
        }
    }
}

// MARK: - Notifications row

/// What the Notifications row shows, and what tapping it does, for the iOS permission.
enum NotificationRowState: Equatable {
    /// iOS hasn't answered yet (the first read is still on its way).
    case checking
    /// Lore may notify. Tapping opens iOS Settings, where it can be turned off.
    case on
    /// The person said no. Only iOS Settings can change that.
    case off
    /// Never asked. Tapping shows the iOS prompt.
    case ask

    init(status: UNAuthorizationStatus?) {
        guard let status else { self = .checking; return }
        switch status {
        case .authorized, .provisional, .ephemeral: self = .on
        case .notDetermined: self = .ask
        case .denied: self = .off
        @unknown default: self = .off
        }
    }

    /// The value on the right of the row.
    var value: String {
        switch self {
        case .checking: return ""
        case .on: return "On"
        case .off: return "Off"
        case .ask: return "Continue"
        }
    }

    /// True when tapping should open iOS Settings rather than ask.
    var opensSystemSettings: Bool { self == .on || self == .off }
}

// MARK: - Account and About

enum SettingsInfo {
    /// The contact address published in docs/privacy-policy.md and docs/terms.md.
    static let feedbackAddress = "nbutler070@gmail.com"
    static let privacyPolicyURL = URL(string: "https://loreapplication.github.io/Lore/privacy.html")!
    static let termsURL = URL(string: "https://loreapplication.github.io/Lore/terms.html")!

    /// "1.0 (1)". Either half alone if the other is missing, and a dash if both are.
    static func versionText(short: String?, build: String?) -> String {
        let s = short?.trimmingCharacters(in: .whitespaces) ?? ""
        let b = build?.trimmingCharacters(in: .whitespaces) ?? ""
        switch (s.isEmpty, b.isEmpty) {
        case (false, false): return "\(s) (\(b))"
        case (false, true): return s
        case (true, false): return b
        case (true, true): return "—"
        }
    }

    /// This build's version, from Info.plist.
    static var appVersion: String {
        versionText(short: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                    build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
    }

    /// A new email to the feedback address, with the version in the subject.
    static func feedbackURL(version: String) -> URL? {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = feedbackAddress
        c.queryItems = [URLQueryItem(name: "subject", value: "Lore feedback (version \(version))")]
        return c.url
    }

    /// Whether there's an email or a username to show in Account. Without one the row is left out:
    /// "Logged in as —" names no one.
    static func hasAccountLine(email: String?, username: String) -> Bool {
        let known = (email ?? "") + username
        return !known.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The signed-in line in Account: the email, else the @username, else a dash.
    static func accountLine(email: String?, username: String) -> String {
        if let e = email?.trimmingCharacters(in: .whitespacesAndNewlines), !e.isEmpty { return e }
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        return u.isEmpty ? "—" : "@\(u)"
    }
}

// MARK: - Rating Lore

/// Shows Apple's rating prompt when `RatingAsk` says it's time.
@MainActor
enum RatingAskHost {
    private static let key = "ratingAsk.lastVersion"
    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// Lore's own page on the App Store, open at "Write a Review" (Settings).
    static let reviewURL = URL(string: "https://apps.apple.com/app/id6844849858?action=write-review")!

    static func isDue(ownNights: Int, somethingElseDue: Bool) -> Bool {
        #if DEBUG
        // Simulated users and screenshots: Apple's prompt would cover the app.
        if FakeServer.isActive || UserDefaults.standard.string(forKey: "LoreShotScreen") != nil { return false }
        #endif
        return RatingAsk.isDue(ownNights: ownNights, version: version,
                               lastAskedVersion: UserDefaults.standard.string(forKey: key),
                               somethingElseDue: somethingElseDue)
    }

    static func ask() {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return }
        UserDefaults.standard.set(version, forKey: key)
        AppStore.requestReview(in: scene)
    }
}
