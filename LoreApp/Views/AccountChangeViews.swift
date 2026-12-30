import SwiftUI
import UIKit
import LoreCore

// Settings, Account: change your email and your password. Both ask for the current password first
// (`SupabaseAPI.signInAgain`). The rules and words are in LoreCore (`EmailChange`, `PasswordChange`).

/// Settings → Account → Email. The new address gets a link, and nothing changes until it's opened.
struct ChangeEmailView: View {
    @ObservedObject var auth: AuthModel
    let logIn: AccountLogIn
    /// How the account logs in after a link went out, so Settings can show what's waiting.
    let onSent: (AccountLogIn) -> Void

    @State private var email = ""
    @State private var password = ""
    @State private var sentTo: String?
    @State private var error: String?
    @State private var sending = false
    /// Tests and screenshots swap this.
    var send: (String, String) async throws -> AccountLogIn = {
        try await SupabaseAPI.shared.changeEmail(to: $0, password: $1)
    }

    var body: some View {
        AccountChangePage(title: EmailChange.title, auth: auth, email: logIn.email, error: error) {
            AccountChangeLine(text: line)
            if sentTo == nil, let pending = logIn.pendingEmail {
                AccountChangeLine(text: EmailChange.waiting(pending))
            }
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(label: EmailChange.newField)
                AppTextField(placeholder: LoginView.emailPlaceholder, text: $email, singleLine: true,
                             label: EmailChange.newField, input: .email.withContentType(.emailAddress))
                    .accessibilityIdentifier("changeEmail.email")
            }
            .disabled(sending)
            AccountPasswordField(label: EmailChange.passwordField, text: $password, type: .password)
                .disabled(sending)
        } button: {
            PrimaryButton(title: sending ? "Sending…" : (sentTo == nil ? EmailChange.send : "Send again"),
                          disabled: sending, busy: sending) { submit() }
        }
    }

    private var line: String {
        guard let sentTo else { return EmailChange.note }
        // Older versions of Supabase Auth could change it at once: then say that, not that a link went.
        if logIn.email?.caseInsensitiveCompare(sentTo) == .orderedSame { return EmailChange.done(sentTo) }
        return EmailChange.sent(to: sentTo, from: logIn.email ?? "your old email")
    }

    private func submit() {
        guard !sending else { return }
        error = EmailChange.problem(current: logIn.email, typed: email, password: password)
        guard error == nil else { return }
        sending = true
        let new = SupabaseAPI.cleanEmail(email)
        Task {
            do {
                let now = try await send(new, password)
                onSent(now)
                sentTo = new
                UIAccessibility.post(notification: .announcement, argument: line)
            } catch {
                self.error = authFailureMessage(error, fallback: EmailChange.failed)
            }
            sending = false
        }
    }
}

/// Settings → Account → Change password.
struct ChangePasswordView: View {
    @ObservedObject var auth: AuthModel
    let email: String?

    @State private var current = ""
    @State private var new = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var saving = false
    @State private var done = false
    @Environment(\.dismiss) private var dismiss
    /// Tests and screenshots swap this.
    var save: (String, String) async throws -> Void = {
        try await SupabaseAPI.shared.changePassword(from: $0, to: $1)
    }

    var body: some View {
        AccountChangePage(title: PasswordChange.title, auth: auth, email: done ? nil : email, error: error) {
            if done {
                AccountChangeLine(text: PasswordChange.done)
            } else {
                Group {
                    AccountPasswordField(label: PasswordChange.currentField, text: $current, type: .password)
                    AccountPasswordField(label: PasswordChange.newField, text: $new, type: .newPassword,
                                         hint: AccountForm.passwordHint)
                    AccountPasswordField(label: PasswordChange.confirmField, text: $confirm, type: .newPassword)
                }
                .disabled(saving)
            }
        } button: {
            if done {
                PrimaryButton(title: "Done") { dismiss() }
            } else {
                PrimaryButton(title: saving ? "Saving…" : PasswordChange.title, disabled: saving, busy: saving) { submit() }
            }
        }
    }

    private func submit() {
        guard !saving else { return }
        error = PasswordChange.problem(current: current, new: new, confirm: confirm, minimum: AccountForm.passwordMinimum)
        guard error == nil else { return }
        saving = true
        Task {
            do {
                try await save(current, new)
                (current, new, confirm) = ("", "", "")
                done = true
                UIAccessibility.post(notification: .announcement, argument: PasswordChange.done)
            } catch {
                self.error = authFailureMessage(error, fallback: PasswordChange.failed)
            }
            saving = false
        }
    }
}

/// Both pages: the fields, the reason it didn't work, the button, and the way out for someone who
/// doesn't know their password (`email` nil leaves that out).
private struct AccountChangePage<Fields: View, Action: View>: View {
    let title: String
    @ObservedObject var auth: AuthModel
    let email: String?
    let error: String?
    @ViewBuilder let fields: () -> Fields
    @ViewBuilder let button: () -> Action
    @State private var showForgot = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                fields()
                if let error {
                    Text(error)
                        .font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                button()
                if email != nil {
                    TextLinkButton(title: PasswordChange.forgot) { showForgot = true }
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(18)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showForgot) {
            ForgotPasswordView(auth: auth, email: email ?? "", isPresented: $showForgot)
        }
        .failureHaptic(error)
        .onChange(of: error) { _, line in
            if let line { UIAccessibility.post(notification: .announcement, argument: line) }
        }
    }
}

private struct AccountChangeLine: View {
    let text: String

    var body: some View {
        WrappingText(text)
            .font(Theme.body).foregroundColor(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A password box as sign-up and the reset page have it.
private struct AccountPasswordField: View {
    let label: String
    @Binding var text: String
    let type: UITextContentType
    var hint: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(label: label)
            SecureField("", text: $text)
                .textContentType(type)
                .accessibilityLabel(label)
                .modifier(AppFieldBox())
            if let hint {
                Text(hint)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One line and OK, over whatever is on screen: a link can open Lore with a sheet up, where the root
/// view's own `.alert` wouldn't show.
@MainActor
enum NoticeAlert {
    static func show(_ line: String) {
        Task {
            // Opened by the link itself, there may be no screen yet.
            for _ in 0..<20 where AgeGateModel.topViewController() == nil {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            let alert = UIAlertController(title: nil, message: line, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            AgeGateModel.topViewController()?.present(alert, animated: true)
        }
    }
}

#if DEBUG
// MARK: - Screenshots (ScreenshotHarness, `account-…`)

enum AccountShots {
    private static let base = ["settings", "settings-waiting", "settings-apple", "email", "email-sent", "password",
                               "password-wrong", "password-done", "username", "username-free", "username-taken", "username-limit"]
    static let screens = Set(base.flatMap { ["account-" + $0, "account-" + $0 + "-dark"] })
}

/// One of them, on made-up accounts. Nothing asks the server.
struct AccountShotScreen: View {
    let name: String
    let model: AppModel
    @ObservedObject var auth: AuthModel
    let privacy: AccountPrivacyModel
    @StateObject private var profile = ProfileModel()
    @StateObject private var username = MyUsernameModel(
        pause: 0,
        fetch: {
            let limit = ScreenshotHarness.screen?.contains("limit") == true
            return UsernameChange.Status(username: "samokafor", changesLeft: limit ? 0 : 2,
                                         nextChangeAt: limit ? Date(timeIntervalSince1970: 1_801_000_000) : nil)
        },
        isFree: { $0 != "ava" }, change: { _ in })

    private static let logIn = AccountLogIn(email: "sam@example.com")

    var body: some View {
        content.onAppear { if !auth.isLoggedIn { auth.currentUsername = "samokafor" } }
    }

    @ViewBuilder private var content: some View {
        switch name.replacingOccurrences(of: "-dark", with: "") {
        case "account-settings": settings(Self.logIn)
        case "account-settings-waiting":
            settings(AccountLogIn(email: "sam@example.com", pendingEmail: "sam.okafor@example.com"))
        case "account-settings-apple":
            settings(AccountLogIn(email: "x7k2m9@privaterelay.appleid.com", onlyApple: true))
        case "account-email":
            NavigationStack { ChangeEmailView(auth: auth, logIn: Self.logIn, sentTo: nil) }
        case "account-email-sent":
            NavigationStack { ChangeEmailView(auth: auth, logIn: Self.logIn, sentTo: "sam.okafor@example.com") }
        case "account-password": NavigationStack { ChangePasswordView(auth: auth, email: "sam@example.com") }
        case "account-password-wrong":
            NavigationStack { ChangePasswordView(auth: auth, error: PasswordChange.wrongCurrent, done: false) }
        case "account-password-done":
            NavigationStack { ChangePasswordView(auth: auth, error: nil, done: true) }
        default:
            EditProfileView(profile: profile, auth: auth, isPresented: .constant(true), username: username)
                .task {
                    profile.displayName = "Sam Okafor"
                    await username.load()
                    if name.contains("free") { username.field?.typed("sam.nyc") }
                    if name.contains("taken") { username.field?.typed("ava") }
                }
        }
    }

    private func settings(_ logIn: AccountLogIn) -> some View {
        SettingsView(model: model, auth: auth, profile: profile, privacy: privacy, isPresented: .constant(true),
                     demoLogIn: logIn)
    }
}

extension ChangeEmailView {
    init(auth: AuthModel, logIn: AccountLogIn, sentTo: String?) {
        self.auth = auth
        self.logIn = logIn
        onSent = { _ in }
        _email = State(initialValue: sentTo ?? "")
        _password = State(initialValue: sentTo == nil ? "" : "example-pw")
        _sentTo = State(initialValue: sentTo)
    }
}

extension ChangePasswordView {
    init(auth: AuthModel, error: String?, done: Bool) {
        self.auth = auth
        email = "sam@example.com"
        _current = State(initialValue: "example-pw")
        _new = State(initialValue: "example-new-pw")
        _confirm = State(initialValue: "example-new-pw")
        _error = State(initialValue: error)
        _done = State(initialValue: done)
    }
}
#endif
