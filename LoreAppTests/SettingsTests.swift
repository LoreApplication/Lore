import XCTest
import SwiftUI
import UIKit
import UserNotifications
@testable import LoreApp

/// The Settings screen's small decisions: the stored appearance, the Notifications row,
/// and the About values. All offline.
final class SettingsTests: XCTestCase {

    // MARK: Appearance

    /// The facelift is dark first: nothing chosen means Dark (it was Match system).
    func testDefaultIsDark() {
        XCTAssertEqual(AppearancePreference.defaultValue, .dark)
        XCTAssertEqual(AppearancePreference(stored: nil), .dark)
    }

    func testStoredRawValuesMap() {
        XCTAssertEqual(AppearancePreference(stored: "light"), .light)
        XCTAssertEqual(AppearancePreference(stored: "dark"), .dark)
        XCTAssertEqual(AppearancePreference(stored: "system"), .system)
    }

    func testRawValuesAreStable() {
        // These strings are saved on people's phones. Renaming one would reset their choice.
        XCTAssertEqual(AppearancePreference.light.rawValue, "light")
        XCTAssertEqual(AppearancePreference.dark.rawValue, "dark")
        XCTAssertEqual(AppearancePreference.system.rawValue, "system")
        XCTAssertEqual(AppearancePreference.storageKey, "settings.appearance")
    }

    func testUnknownStoredValueFallsBackToTheDefault() {
        XCTAssertEqual(AppearancePreference(stored: ""), .dark)
        XCTAssertEqual(AppearancePreference(stored: "Dark"), .dark)
        XCTAssertEqual(AppearancePreference(stored: "sepia"), .dark)
        // Someone who picked Match system or Light keeps it.
        XCTAssertEqual(AppearancePreference(stored: "system"), .system)
        XCTAssertEqual(AppearancePreference(stored: "light"), .light)
    }

    func testColorSchemeMapping() {
        XCTAssertEqual(AppearancePreference.light.colorScheme, .light)
        XCTAssertEqual(AppearancePreference.dark.colorScheme, .dark)
        XCTAssertNil(AppearancePreference.system.colorScheme)
    }

    func testInterfaceStyleMapping() {
        XCTAssertEqual(AppearancePreference.light.interfaceStyle, .light)
        XCTAssertEqual(AppearancePreference.dark.interfaceStyle, .dark)
        XCTAssertEqual(AppearancePreference.system.interfaceStyle, .unspecified)
    }

    func testPickerOffersThreeChoicesWithLabels() {
        XCTAssertEqual(AppearancePreference.allCases.map(\.label), ["Light", "Dark", "Match system"])
    }

    // MARK: Notifications row

    func testNotificationRowState() {
        XCTAssertEqual(NotificationRowState(status: nil), .checking)
        XCTAssertEqual(NotificationRowState(status: .authorized), .on)
        XCTAssertEqual(NotificationRowState(status: .provisional), .on)
        XCTAssertEqual(NotificationRowState(status: .ephemeral), .on)
        XCTAssertEqual(NotificationRowState(status: .denied), .off)
        XCTAssertEqual(NotificationRowState(status: .notDetermined), .ask)
    }

    func testNotificationRowValues() {
        XCTAssertEqual(NotificationRowState.on.value, "On")
        XCTAssertEqual(NotificationRowState.off.value, "Off")
        XCTAssertEqual(NotificationRowState.ask.value, "Continue")
        XCTAssertEqual(NotificationRowState.checking.value, "")
    }

    func testOnlyAnsweredPermissionsOpenSystemSettings() {
        XCTAssertTrue(NotificationRowState.on.opensSystemSettings)
        XCTAssertTrue(NotificationRowState.off.opensSystemSettings)
        XCTAssertFalse(NotificationRowState.ask.opensSystemSettings)
        XCTAssertFalse(NotificationRowState.checking.opensSystemSettings)
    }

    // MARK: Version

    func testVersionText() {
        XCTAssertEqual(SettingsInfo.versionText(short: "1.0", build: "1"), "1.0 (1)")
        XCTAssertEqual(SettingsInfo.versionText(short: "2.3.1", build: "47"), "2.3.1 (47)")
        XCTAssertEqual(SettingsInfo.versionText(short: "1.0", build: nil), "1.0")
        XCTAssertEqual(SettingsInfo.versionText(short: "1.0", build: " "), "1.0")
        XCTAssertEqual(SettingsInfo.versionText(short: nil, build: "5"), "5")
        XCTAssertEqual(SettingsInfo.versionText(short: nil, build: nil), "—")
    }

    // MARK: Feedback and links

    func testFeedbackURLGoesToThePublishedAddressWithTheVersion() throws {
        let url = try XCTUnwrap(SettingsInfo.feedbackURL(version: "1.0 (1)"))
        XCTAssertEqual(url.scheme, "mailto")
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.path, "nbutler070@gmail.com")
        XCTAssertEqual(parts.queryItems?.first(where: { $0.name == "subject" })?.value,
                       "Lore feedback (version 1.0 (1))")
        // Spaces must be encoded or Mail drops the subject.
        XCTAssertFalse(url.absoluteString.contains(" "))
    }

    func testLegalLinksMatchTheSignUpScreen() {
        XCTAssertEqual(SettingsInfo.privacyPolicyURL.absoluteString,
                       "https://loreapplication.github.io/Lore/privacy.html")
        XCTAssertEqual(SettingsInfo.termsURL.absoluteString,
                       "https://loreapplication.github.io/Lore/terms.html")
    }

    // MARK: Signed-in line

    func testAccountLinePrefersEmail() {
        XCTAssertEqual(SettingsInfo.accountLine(email: "ben@example.com", username: "ben"), "ben@example.com")
    }

    func testAccountLineFallsBackToUsernameThenDash() {
        XCTAssertEqual(SettingsInfo.accountLine(email: nil, username: "ben"), "@ben")
        XCTAssertEqual(SettingsInfo.accountLine(email: "  ", username: "ben"), "@ben")
        XCTAssertEqual(SettingsInfo.accountLine(email: nil, username: ""), "—")
    }
}
