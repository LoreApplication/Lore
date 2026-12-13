import SwiftUI
import LoreCore

struct LoginView: View {
    @ObservedObject var auth: AuthModel
    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var username = ""
    @State private var phone = ""
    @State private var password = ""
    @State private var inviteCode = ""
    @State private var error: String?
    @State private var loading = false
    @State private var showReset = false

    enum Mode { case signIn, signUp }

    /// `startMode`, and the filled fields and error, are for the UI preview's screenshots; the
    /// app always starts on an empty sign-in form.
    init(auth: AuthModel, startMode: Mode = .signIn, previewEmail: String = "", previewUsername: String = "",
         previewPassword: String = "", previewInviteCode: String = "", previewError: String? = nil) {
        self.auth = auth
        _mode = State(initialValue: startMode)
        _email = State(initialValue: previewEmail)
        _username = State(initialValue: previewUsername)
        _password = State(initialValue: previewPassword)
        _inviteCode = State(initialValue: previewInviteCode)
        _error = State(initialValue: previewError)
    }

    /// The email fields' placeholder. An address is one value on one line: short enough to fit
    /// the field at accessibility XL text, with no break marks ("you@example.com" broke into
    /// "you@example." / "com").
    static let emailPlaceholder = "you@email.com"

    /// Password AutoFill (BB-43). The email is the account's user name, so iOS fills it with the
    /// saved password, and saves the email (not the Lore username) with a new account's password.
    static let emailInput = AppFieldInput.email.withContentType(.username)
    /// Sign-up's Lore username is a public handle, not what you log in with. Tagged `.nickname`
    /// so AutoFill never takes it for the login's user name and saves it with the password.
    static let usernameInput = AppFieldInput.username.withContentType(.nickname)
    /// Log in fills the saved password; sign up gets a new one (and iOS's strong password offer).
    static func passwordContentType(_ mode: Mode) -> UITextContentType {
        mode == .signIn ? .password : .newPassword
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Lore")
                        .font(Theme.display)
                        .foregroundColor(Theme.text)
                        .padding(.top, 60).padding(.bottom, Theme.spaceXS)
                    Text(mode == .signIn ? "Welcome back." : "Create your account.")
                        .font(Theme.body).foregroundColor(Theme.textSecondary)
                        .padding(.bottom, 28)

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Email")
                        AppTextField(placeholder: LoginView.emailPlaceholder, text: $email, singleLine: true,
                                     input: LoginView.emailInput)
                    }.padding(.bottom, 14)

                    if mode == .signUp {
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Invite code")
                            AppTextField(placeholder: "From a friend", text: $inviteCode)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                            Text("Lore is invite-only. Ask a friend for their code.")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }.padding(.bottom, 14)

                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Username")
                            AppTextField(placeholder: "yourname", text: $username, singleLine: true,
                                         input: LoginView.usernameInput)
                        }.padding(.bottom, 14)

                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Phone (optional)")
                            AppTextField(placeholder: "(555) 555-5555", text: $phone, singleLine: true, input: .phone)
                        }.padding(.bottom, 14)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Password")
                        // Same box, outline and text size as the email field above it.
                        SecureField("", text: $password)
                            .textContentType(LoginView.passwordContentType(mode))
                            // The field has no title of its own, so VoiceOver read it with no name.
                            .accessibilityLabel("Password")
                            .modifier(AppFieldBox())
                    }.padding(.bottom, Theme.spaceSM)

                    if mode == .signIn {
                        Button("Forgot password?") { showReset = true }
                            .font(Theme.caption).fontWeight(.semibold)
                            .foregroundColor(Theme.accent)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.bottom, Theme.spaceSM)
                    }

                    if let error = error {
                        Text(error)
                            .font(Theme.caption).foregroundColor(Theme.accent)
                            .padding(.top, Theme.spaceXS).padding(.bottom, Theme.spaceSM)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    PrimaryButton(
                        title: loading ? (mode == .signIn ? "Logging in…" : "Signing up…")
                                       : (mode == .signIn ? "Log in" : "Sign up"),
                        disabled: loading
                    ) { submit() }
                    .padding(.top, Theme.spaceSM)

                    if mode == .signUp {
                        // App Review guideline 1.2: people agree to the terms (no tolerance for
                        // objectionable content or abusive users) before they can post anything.
                        Text("By signing up, you agree to the [Terms](https://loreapplication.github.io/Lore/terms.html) and [Privacy Policy](https://loreapplication.github.io/Lore/privacy.html). Lore has no tolerance for objectionable content or abusive users.")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .tint(Theme.accent)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, Theme.spaceSM)
                    }

                    Button(action: {
                        mode = mode == .signIn ? .signUp : .signIn
                        error = nil
                    }) {
                        Text(mode == .signIn
                             ? "Don't have an account? Sign up"
                             : "Already have an account? Log in")
                            .font(Theme.body).fontWeight(.semibold)
                            .foregroundColor(Theme.accent)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.spaceLG)
                }
                .padding(.horizontal, Theme.spaceXL)
            }
            .sheet(isPresented: $showReset) {
                ForgotPasswordView(auth: auth, email: email, isPresented: $showReset)
            }
            .onAppear { applyPendingInvite(); applySignUpNotice() }
            .onChange(of: auth.pendingInviteCode) { _, _ in applyPendingInvite() }
            .onChange(of: auth.signUpNotice) { _, _ in applySignUpNotice() }
        }
    }

    /// A sign-up that stopped partway was found at launch: show why on the sign-up form.
    private func applySignUpNotice() {
        guard let notice = auth.signUpNotice else { return }
        auth.signUpNotice = nil
        mode = .signUp
        error = notice
    }

    private func applyPendingInvite() {
        let code = auth.pendingInviteCode.trimmingCharacters(in: .whitespaces)
        guard !code.isEmpty else { return }
        inviteCode = code
        mode = .signUp
    }

    private func submit() {
        error = nil
        loading = true
        Task {
            if mode == .signIn {
                error = await auth.signIn(email: email, password: password)
            } else {
                let u = username.trimmingCharacters(in: .whitespaces)
                let code = inviteCode.trimmingCharacters(in: .whitespaces)
                guard !code.isEmpty else { error = "An invite code is required to join."; loading = false; return }
                guard !u.isEmpty else { error = "Username is required."; loading = false; return }
                error = await auth.signUp(email: email, password: password, username: u,
                                          phone: phone.isEmpty ? nil : phone, inviteCode: code)
            }
            loading = false
        }
    }
}

/// Login → Forgot password? Emails a reset link. Tapping it on this phone opens the app at
/// `lore://reset-password`, which shows `SetNewPasswordView`.
struct ForgotPasswordView: View {
    @ObservedObject var auth: AuthModel
    @State var email: String
    @Binding var isPresented: Bool
    @State private var sent = false
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Spacer()
                        Button(sent ? "Done" : "Cancel") { isPresented = false }
                            .font(Theme.body).foregroundColor(Theme.textSecondary)
                    }
                    .padding(.top, Theme.spaceLG)

                    Text("Reset password")
                        .font(Theme.title).foregroundColor(Theme.text)
                        .padding(.top, Theme.spaceSM).padding(.bottom, Theme.spaceXS)
                    Text(sent
                         ? "If \(TextBreaks.wrappable(email)) has a Lore account, we sent it a link. Open the email on this phone and tap the link to choose a new password."
                         : "Enter your email and we'll send you a link to reset your password.")
                        .font(Theme.body).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 24)

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Email")
                        AppTextField(placeholder: LoginView.emailPlaceholder, text: $email, singleLine: true,
                                     input: .email)
                    }.padding(.bottom, 14)

                    if let error = error {
                        Text(error)
                            .font(Theme.caption).foregroundColor(Theme.accent)
                            .padding(.vertical, Theme.spaceXS)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    PrimaryButton(
                        title: loading ? "Sending…" : (sent ? "Send again" : "Send reset link"),
                        disabled: loading
                    ) { send() }
                    .padding(.top, Theme.spaceSM)
                }
                .padding(.horizontal, Theme.spaceXL)
            }
        }
    }

    private func send() {
        let e = SupabaseAPI.cleanEmail(email)
        guard e.contains("@") else { error = "Enter the email you signed up with."; return }
        error = nil; loading = true
        Task {
            error = await auth.sendPasswordResetEmail(email: e)
            if error == nil { sent = true }
            loading = false
        }
    }
}

/// Shown when a reset link opens the app: choose a new password, then you're signed in.
struct SetNewPasswordView: View {
    @ObservedObject var auth: AuthModel
    @State private var password = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Spacer()
                        Button("Cancel") { auth.cancelPasswordRecovery() }
                        .font(Theme.body).foregroundColor(Theme.textSecondary)
                    }
                    .padding(.top, Theme.spaceLG)

                    Text("Choose a new password")
                        .font(Theme.title).foregroundColor(Theme.text)
                        .padding(.top, Theme.spaceSM).padding(.bottom, 24)

                    if let linkError = auth.passwordRecoveryError {
                        Text(linkError)
                            .font(Theme.body).foregroundColor(Theme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        passwordField("New password", text: $password)
                        passwordField("Confirm new password", text: $confirm)

                        if let error = error {
                            Text(error)
                                .font(Theme.caption).foregroundColor(Theme.accent)
                                .padding(.vertical, Theme.spaceXS)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        PrimaryButton(title: loading ? "Saving…" : "Save and log in",
                                      disabled: loading) { save() }
                            .padding(.top, Theme.spaceSM)
                    }
                }
                .padding(.horizontal, Theme.spaceXL)
            }
        }
        .interactiveDismissDisabled()
    }

    private func passwordField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(label: label)
            SecureField("At least 6 characters", text: text)
                .textContentType(.newPassword)
                // VoiceOver names the field by its visible label, not by the placeholder.
                .accessibilityLabel(label)
                .modifier(AppFieldBox())
        }.padding(.bottom, 14)
    }

    private func save() {
        guard password.count >= 6 else { error = "Use at least 6 characters."; return }
        guard password == confirm else { error = "The two passwords don't match."; return }
        error = nil; loading = true
        Task {
            error = await auth.setNewPassword(password)
            loading = false
        }
    }
}
