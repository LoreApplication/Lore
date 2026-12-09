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
