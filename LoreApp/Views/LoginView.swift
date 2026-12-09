import SwiftUI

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
                        AppTextField(placeholder: "you@example.com", text: $email)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.emailAddress)
                            .autocorrectionDisabled()
                    }.padding(.bottom, 14)

                    if mode == .signUp {
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Invite code")
                            AppTextField(placeholder: "Enter your invite code", text: $inviteCode)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                            Text("Lore is invite-only. Ask a friend for their code.")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        }.padding(.bottom, 14)

                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Username")
                            AppTextField(placeholder: "yourname", text: $username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }.padding(.bottom, 14)

                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Phone (optional)")
                            AppTextField(placeholder: "(555) 555-5555", text: $phone)
                                .keyboardType(.phonePad)
                        }.padding(.bottom, 14)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Password")
                        SecureField("", text: $password)
                            .font(Theme.body)
                            .padding(Theme.spaceMD)
                            .background(Theme.surface).cornerRadius(Theme.radiusMD)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                    }.padding(.bottom, Theme.spaceSM)

                    if mode == .signIn {
                        Button("Forgot password?") { showReset = true }
                            .font(Theme.caption).fontWeight(.semibold)
                            .foregroundColor(Theme.accent)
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
                        title: loading ? "Please wait…" : (mode == .signIn ? "Log in" : "Sign up"),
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
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.spaceLG)
                }
                .padding(.horizontal, Theme.spaceXL)
            }
            .sheet(isPresented: $showReset) {
                ForgotPasswordView(auth: auth, email: email, isPresented: $showReset)
            }
            .onAppear { applyPendingInvite() }
            .onChange(of: auth.pendingInviteCode) { _, _ in applyPendingInvite() }
        }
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

/// Login → Forgot password? Two steps: email a code, then enter the code and a new password.
/// A correct code signs the person straight in.
struct ForgotPasswordView: View {
    @ObservedObject var auth: AuthModel
    @State var email: String
    @Binding var isPresented: Bool
    @State private var codeSent = false
    @State private var code = ""
    @State private var newPassword = ""
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Spacer()
                        Button("Cancel") { isPresented = false }
                            .font(Theme.body).foregroundColor(Theme.textSecondary)
                    }
                    .padding(.top, Theme.spaceLG)

                    Text("Reset password")
                        .font(Theme.title).foregroundColor(Theme.text)
                        .padding(.top, Theme.spaceSM).padding(.bottom, Theme.spaceXS)
                    Text(codeSent
                         ? "If \(email) has a Lore account, we sent it a code. Enter it below with a new password."
                         : "Enter your email and we'll send you a code to reset your password.")
                        .font(Theme.body).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 24)

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Email")
                        AppTextField(placeholder: "you@example.com", text: $email)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.emailAddress)
                            .autocorrectionDisabled()
                            .disabled(codeSent)
                    }.padding(.bottom, 14)

                    if codeSent {
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Code from the email")
                            AppTextField(placeholder: "123456", text: $code)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                        }.padding(.bottom, 14)

                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "New password")
                            SecureField("At least 6 characters", text: $newPassword)
                                .textContentType(.newPassword)
                                .font(Theme.body)
                                .padding(Theme.spaceMD)
                                .background(Theme.surface).cornerRadius(Theme.radiusMD)
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                        }.padding(.bottom, Theme.spaceSM)
                    }

                    if let error = error {
                        Text(error)
                            .font(Theme.caption).foregroundColor(Theme.accent)
                            .padding(.vertical, Theme.spaceXS)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    PrimaryButton(
                        title: loading ? "Please wait…" : (codeSent ? "Reset password" : "Send code"),
                        disabled: loading
                    ) { codeSent ? reset() : send() }
                    .padding(.top, Theme.spaceSM)

                    if codeSent {
                        Button("Send a new code") { send() }
                            .font(Theme.body).fontWeight(.semibold)
                            .foregroundColor(Theme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.top, Theme.spaceLG)
                            .disabled(loading)
                    }
                }
                .padding(.horizontal, Theme.spaceXL)
            }
        }
    }

    private func send() {
        let e = email.trimmingCharacters(in: .whitespaces)
        guard e.contains("@") else { error = "Enter the email you signed up with."; return }
        error = nil; loading = true
        Task {
            error = await auth.sendPasswordResetCode(email: e)
            if error == nil { codeSent = true; code = "" }
            loading = false
        }
    }

    private func reset() {
        let c = code.trimmingCharacters(in: .whitespaces)
        guard !c.isEmpty else { error = "Enter the code from the email."; return }
        guard newPassword.count >= 6 else { error = "Use at least 6 characters."; return }
        error = nil; loading = true
        Task {
            error = await auth.resetPassword(email: email.trimmingCharacters(in: .whitespaces),
                                             code: c, newPassword: newPassword)
            loading = false
            if error == nil { isPresented = false }
        }
    }
}
