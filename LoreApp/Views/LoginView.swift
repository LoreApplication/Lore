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
                        .font(.system(size: 34, weight: .semibold, design: .serif))
                        .foregroundColor(Theme.text)
                        .padding(.top, 60).padding(.bottom, Theme.spaceXS)
                    Text(mode == .signIn ? "Welcome back." : "Create your account.")
                        .font(.system(size: 14)).foregroundColor(Theme.textSecondary)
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
                                .font(.system(size: 11)).foregroundColor(Theme.textSecondary)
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
                            .font(.system(size: 15))
                            .padding(Theme.spaceMD)
                            .background(Theme.surface).cornerRadius(Theme.radiusMD)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                    }.padding(.bottom, Theme.spaceSM)

                    if let error = error {
                        Text(error)
                            .font(.system(size: 12.5)).foregroundColor(Theme.accent)
                            .padding(.top, Theme.spaceXS).padding(.bottom, Theme.spaceSM)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    PrimaryButton(
                        title: loading ? "Please wait…" : (mode == .signIn ? "Log in" : "Sign up"),
                        disabled: loading
                    ) { submit() }
                    .padding(.top, Theme.spaceSM)

                    Button(action: {
                        mode = mode == .signIn ? .signUp : .signIn
                        error = nil
                    }) {
                        Text(mode == .signIn
                             ? "Don't have an account? Sign up"
                             : "Already have an account? Log in")
                            .font(.system(size: 13, weight: .semibold))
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
