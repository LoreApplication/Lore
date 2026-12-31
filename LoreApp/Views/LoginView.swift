import AuthenticationServices
import SwiftUI
import LoreCore
#if canImport(DeclaredAgeRange)
import DeclaredAgeRange
#endif

struct LoginView: View {
    @ObservedObject var auth: AuthModel
    /// Log in or sign up, once switched; until then `startsOn`.
    @State private var pickedMode: Mode? = nil
    private var mode: Mode { pickedMode ?? startsOn }
    /// Sign up's 18+ check (Apple's age range sheet, then a dialog of Lore's only if needed).
    @StateObject private var ageGate = AgeGateModel()
    @State private var email = ""
    @State private var username = ""
    @State private var phone = ""
    @State private var password = ""
    @State private var error: String?
    @State private var loading = false
    /// The "Reset password" sheet. Not private so tests can start with it open.
    @State var showReset = false
    /// The form it opens on. LoreApp passes `firstMode`: Sign up on a phone that has never had
    /// an account on Lore, Log in on one that has.
    var startsOn: Mode = .signIn
    /// An invite link holding a spot on a night is waiting (`PendingClaimStore`): the night's
    /// preview shows, and the button says "Sign up and get the night".
    @State private var holdsNight = false
    /// Sign up opens on "What do your friends call you?" (first run's step 1), then this form.
    var asksName = false
    @State private var firstName = ""
    @State private var nameDone = false
    @StateObject private var signUpPhoto = SignUpPhoto()
    @StateObject private var handleModel = FirstRunHandleModel { await SupabaseAPI.shared.usernameIsFree($0) }
    /// An invite link has switched to Sign up already (`AccountForm.inviteOpensSignUp`).
    @State private var inviteOpened = false
    /// One arrived while the form was being sent.
    @State private var inviteWaits = false
    /// Signed in with Apple with no profile yet: the sign-up form then asks for no email or password.
    @State private var appleSignUp: SupabaseAPI.AppleSignUp?
    @State private var appleNonce: String?
    /// Apple gives the name only the first time: kept until they're in, as the App Clip does.
    private let appleName = ClipAppleName()
    /// Apple's tap is making the account, so nothing asks about one they may have.
    @State private var appleAtOnce = false
    /// Left that sign-up to log in: the account they have was made with an email.
    @State private var leftApple = false
    @Environment(\.colorScheme) private var scheme
    private var showsName: Bool { asksName && mode == .signUp && !nameDone }

    enum Mode { case signIn, signUp }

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

    /// The line under the wordmark. A night link opened signed out waits for the login, and says so.
    /// `leftApple`: Apple's button didn't find their account, so it says what will.
    static func subtitle(_ mode: Mode, nightHeld: Bool, planHeld: Bool = false, leftApple: Bool = false) -> String {
        if mode == .signIn && leftApple { return "Log in with the email you joined with." }
        if planHeld && !nightHeld {
            return mode == .signIn ? "Log in to open that plan." : "Sign up to open that plan."
        }
        switch mode {
        case .signIn: return nightHeld ? "Log in to see that night." : "Welcome back."
        case .signUp: return nightHeld ? "Sign up to see that night." : "Create your account."
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    /// The message and the button that caused it, for scrolling.
    static let answerID = "login.answer"

    /// Space above the wordmark. Less at the accessibility sizes, where the form needs the room.
    static func topSpace(at size: DynamicTypeSize) -> CGFloat {
        size.isAccessibilitySize ? Theme.spaceLG : 67
    }

    var body: some View {
        ScrollViewReader { proxy in
            screen
                // Over the name page too, where the account can be made.
                .overlay {
                    if let dialog = ageGate.dialog {
                        AgeGateDialogView(dialog: dialog, onChoose: ageGate.choose)
                            .transition(.opacity)
                    }
                }
                .animation(Facelift.Motion.quick, value: ageGate.dialog)
                // At the largest text sizes the message can land below the screen, so a failed
                // try looked like nothing had happened.
                .onChange(of: error) { _, message in
                    if message != nil { showAnswer(proxy) }
                }
                .onAppear {
                    if error != nil { showAnswer(proxy, animated: false) }
                }
        }
        .failureHaptic(error)
    }

    /// Scrolls just enough to show the message with its button. Nothing moves if they're in view.
    private func showAnswer(_ proxy: ScrollViewProxy, animated: Bool = true) {
        // After the message is laid out.
        DispatchQueue.main.async {
            withAnimation(animated ? Animation.default : nil) { proxy.scrollTo(Self.answerID) }
        }
    }

    @ViewBuilder private var screen: some View {
        if showsName {
            FirstRunNameView(name: $firstName, model: handleModel, photo: signUpPhoto,
                             invited: holdsNight ? auth.pendingInviteNight : nil,
                             asksAboutAccount: appleSignUp != nil && !appleAtOnce,
                             account: LaunchFlags.simpleSignUp ? accountOnNamePage : nil,
                             onContinue: {
                                 username = handleModel.handle
                                 // Signed in with Apple already: that's everything.
                                 if LaunchFlags.simpleSignUp, appleSignUp != nil { submit() } else { nameDone = true }
                             },
                             onLogIn: switchForm)
                .onAppear { applyPendingInvite(appeared: true); applySignUpNotice() }
                .onChange(of: auth.pendingInviteCode) { _, _ in applyPendingInvite() }
                .onChange(of: auth.pendingInviteNight) { _, _ in applyPendingInvite() }
                .onChange(of: auth.signUpNotice) { _, _ in applySignUpNotice() }
        } else {
            form
        }
    }

    private var accountOnNamePage: FirstRunAccount {
        FirstRunAccount(appleButton: AnyView(appleButton(height: 58)), isBusy: loading, problem: error,
                        onEmail: { error = nil; username = handleModel.handle; nameDone = true })
    }

    private var form: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LoreWordmark(isHeader: true)
                        .padding(.top, Self.topSpace(at: typeSize)).padding(.bottom, Theme.spaceXS + 7)
                    Text(LoginView.subtitle(mode, nightHeld: auth.pendingNightId != nil, planHeld: auth.pendingPlanToken != nil,
                                            leftApple: leftApple))
                        .font(Theme.body).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 28)

                    // "Noah added you to WV Holiday Bar Crawl", from the invite link (C2).
                    if mode == .signUp, holdsNight, let night = auth.pendingInviteNight {
                        InvitedNightCard(night: night)
                            .padding(.bottom, 20)
                    }

                    if appleSignUp == nil {
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Email")
                            AppTextField(placeholder: LoginView.emailPlaceholder, text: $email, singleLine: true,
                                         input: LoginView.emailInput)
                        }.padding(.bottom, 14)
                    }

                    // Open sign-up: no invite code box. A friend's invite link still brings its code
                    // (`auth.pendingInviteCode`), which credits that friend; see `submit()`.
                    if mode == .signUp {
                        if asksName {
                            // Picked on the page before; a tap goes back to change it.
                            Button(action: changeUsername) {
                                HStack {
                                    Text("@\(username)").fontWeight(.semibold).foregroundColor(Theme.text)
                                    Spacer(minLength: Theme.spaceSM)
                                    Text("Change").fontWeight(.semibold).foregroundColor(Theme.accent)
                                }
                                .font(Theme.body)
                                .minTapTarget()
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Username \(username). Change")
                            // The username on screen is the one being sent.
                            .disabled(loading)
                            .padding(.bottom, 14)
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                FieldLabel(label: "Username")
                                AppTextField(placeholder: "yourname", text: $username, singleLine: true,
                                             input: LoginView.usernameInput)
                            }.padding(.bottom, 14)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Phone (optional)")
                            AppTextField(placeholder: "(555) 555-5555", text: $phone, singleLine: true, input: .phone)
                        }.padding(.bottom, 14)
                    }

                    if appleSignUp == nil {
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: "Password")
                            // Same box, outline and text size as the email field above it.
                            SecureField("", text: $password)
                                .textContentType(LoginView.passwordContentType(mode))
                                // The field has no title of its own, so VoiceOver read it with no name.
                                .accessibilityLabel("Password")
                                .modifier(AppFieldBox())
                            if mode == .signUp {
                                Text(AccountForm.passwordHint)
                                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }.padding(.bottom, Theme.spaceSM)
                    }

                    if mode == .signIn {
                        Button { showReset = true } label: {
                            Text("Forgot password?")
                                .font(Theme.caption).fontWeight(.semibold)
                                .foregroundColor(Theme.accent)
                                .multilineTextAlignment(.trailing)
                                .minTapTarget(alignment: .trailing)
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        if appleSignUp != nil {
                            HaveAccountCard(disabled: loading, onLogIn: switchForm)
                                .padding(.bottom, Theme.spaceSM)
                        }
                        if let error = error {
                            Text(error)
                                .font(Theme.caption).foregroundColor(Theme.accent)
                                .padding(.top, Theme.spaceXS).padding(.bottom, Theme.spaceSM)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        PrimaryButton(
                            title: AccountForm.submitTitle(mode, loading: loading, holdsNight: holdsNight),
                            disabled: loading
                        ) { submit() }
                        .padding(.top, Theme.spaceSM)
                    }
                    .id(Self.answerID)

                    Group {
                        if appleSignUp == nil { appleButton(height: 50).padding(.top, Theme.spaceMD) }

                        if mode == .signUp {
                            // App Review guideline 1.2: people agree to the terms (no tolerance for
                            // objectionable content or abusive users) before they can post anything.
                            Text("By signing up, you agree to the [Terms](https://loreapplication.github.io/Lore/terms.html) and [Privacy Policy](https://loreapplication.github.io/Lore/privacy.html). Lore has no tolerance for objectionable content or abusive\u{00A0}users.")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .tint(Theme.accent)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, Theme.spaceSM)
                        }
                    }

                    // The question above the button says it instead.
                    if appleSignUp == nil {
                        Button(action: switchForm) {
                            Text(AccountForm.switchTitle(mode))
                                .font(Theme.body).fontWeight(.semibold)
                                .foregroundColor(Theme.accent)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .minTapTarget()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, Theme.spaceSM)
                        // The form on screen is the one being sent.
                        .disabled(loading)
                    }
                }
                .padding(.horizontal, Theme.spaceXL)
                .padding(.bottom, Theme.spaceLG)
            }
            .sheet(isPresented: $showReset) {
                ForgotPasswordView(auth: auth, email: email, isPresented: $showReset)
            }
            // The reset link usually opens Lore with this sheet still up ("Open the email on this
            // phone"). iOS shows one sheet at a time, so the new-password sheet (LoreApp) never
            // came up until this one went.
            .onChange(of: auth.passwordRecoveryPending) { _, pending in
                if pending { showReset = false }
            }
            .onAppear { applyPendingInvite(appeared: true); applySignUpNotice() }
            .onChange(of: auth.pendingInviteCode) { _, _ in applyPendingInvite() }
            .onChange(of: auth.pendingInviteNight) { _, _ in applyPendingInvite() }
            .onChange(of: auth.signUpNotice) { _, _ in applySignUpNotice() }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.switchFormNotification)) { _ in
                switchForm()
            }
            #endif
        }
    }

    /// Apple's own button, as in the App Clip. The same one on both forms: Apple knows whether the
    /// person is new here, and Lore finds out after.
    private func appleButton(height: CGFloat) -> some View {
        SignInWithAppleButton(.continue) { appleNonce = AppleSignIn.prepare($0) } onCompletion: { finishApple($0) }
            .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
            // The style is only read when the button is made.
            .id(scheme)
            .frame(height: height)
            .clipShape(Capsule())
            .disabled(loading)
    }

    private func finishApple(_ result: Result<ASAuthorization, Error>) {
        guard !loading else { return }
        error = nil
        // On the name page, the username there is the one picked.
        if LaunchFlags.simpleSignUp, showsName { username = handleModel.state.canContinue ? handleModel.handle : "" }
        switch AppleSignIn.read(result) {
        case .cancelled:
            return
        case .failed:
            error = appleSignInFailedMessage
        case let .answer(answer):
            guard let nonce = appleNonce else { error = appleSignInFailedMessage; return }
            let given = appleName.name(given: answer.givenName, family: answer.familyName).given
            loading = true
            Task {
                let outcome = await auth.signInWithApple(idToken: answer.idToken, nonce: nonce)
                loading = false
                switch outcome {
                case .signedIn: appleName.forget()
                case .failed(let problem): error = problem
                case .needsProfile(let held): startProfile(held, givenName: given)
                }
            }
        }
    }

    /// Lore has no account for this Apple login. With a username already picked, this goes on as the
    /// Sign up button does. From Log in, the name page comes first, filled in with Apple's name when
    /// it gave one. Until the account is made, both ask about one they may already have.
    private func startProfile(_ held: SupabaseAPI.AppleSignUp, givenName: String?) {
        let ready = AccountForm.finishesAppleAtOnce(mode, username: username,
                                                    hasHadAccount: AccountOnThisPhone().hasHadAccount)
        show(.signUp)
        appleSignUp = held
        if ready {
            appleAtOnce = LaunchFlags.simpleSignUp
            submit()
            return
        }
        if firstName.isEmpty, let givenName, !givenName.isEmpty {
            firstName = String(givenName.prefix(40))
            handleModel.nameChanged(firstName)
        }
    }

    /// Back to the name page. The username is asked about again: it may be why sign-up said no.
    private func changeUsername() {
        error = nil
        handleModel.recheck()
        nameDone = false
    }

    /// "Don't have an account? Sign up" / "Already on Lore? Log in".
    private func switchForm() {
        show(mode == .signIn ? .signUp : .signIn)
        error = nil
    }

    /// Changes between log in and sign up. The password never carries over (see `AccountForm.switching`).
    private func show(_ target: Mode) {
        leftApple = false
        if target == .signIn, let held = appleSignUp {
            appleSignUp = nil
            leftApple = true
            Task { await SupabaseAPI.shared.dropAppleSignUp(held) }
        }
        let next = AccountForm.switching(to: target, from: (mode, email, password))
        pickedMode = next.mode
        email = next.email
        password = next.password
    }

    /// A sign-up that stopped partway was found at launch: show why on the sign-up form.
    private func applySignUpNotice() {
        guard let notice = auth.signUpNotice else { return }
        auth.signUpNotice = nil
        show(.signUp)
        error = notice
    }

    /// `appeared`: the name page or the form just came up, rather than a link just arriving.
    private func applyPendingInvite(appeared: Bool = false) {
        holdsNight = PendingClaimStore().current() != nil
        // The form is being sent: switching it now cleared what was typed under it. After.
        guard !loading else { return inviteWaits = true }
        guard AccountForm.inviteOpensSignUp(code: auth.pendingInviteCode, appeared: appeared,
                                            opened: inviteOpened) else { return }
        inviteOpened = true
        show(.signUp)
    }

    /// What to fix before asking the server, or nil.
    private var formProblem: String? {
        if mode == .signIn { return AccountForm.logInProblem(email: email, password: password) }
        let problem = appleSignUp == nil
            ? AccountForm.signUpProblem(email: email, username: username, password: password)
            : AccountForm.usernameProblem(username)
        return problem ?? (PostFilter.allows(username, firstName) ? nil : PostFilter.refusal)
    }

    private func submit() {
        // Checked here too: a second tap can come in before the button redraws as disabled.
        guard !loading else { return }
        error = formProblem
        guard error == nil else { return }
        loading = true
        // As tapped: an invite link that arrives while this runs can still change the form.
        let (mode, email, password, username, phone) = (mode, email, password, username, phone)
        let held = appleSignUp
        Task {
            // 18+ (LoreCore `AgeGate`): Apple's one-tap age range sheet, folded into the Sign up
            // tap. `AccountForm.signUpProblem` above has already passed, so every form error comes
            // before the sheet, and every sign up goes through the gate.
            if mode == .signUp {
                let gate = await ageGate.run()
                guard gate.passed else {
                    error = gate.message
                    loading = false
                    appleAtOnce = false
                    inviteWaits = false
                    return
                }
            }
            if mode == .signIn {
                error = await auth.signIn(email: email, password: password)
            } else {
                let u = username.trimmingCharacters(in: .whitespaces)
                let code = AccountForm.signUpCode(fromLink: auth.pendingInviteCode) ?? ""
                if let held {
                    error = await auth.finishAppleSignUp(held, username: u, phone: phone.isEmpty ? nil : phone,
                                                         inviteCode: code)
                    // A taken username can be changed. Anything else starts again at Apple's button.
                    if error != nil, error != usernameTakenMessage { appleSignUp = nil }
                } else {
                    error = await auth.signUp(email: email, password: password, username: u,
                                              phone: phone.isEmpty ? nil : phone, inviteCode: code)
                }
                // The name typed first, and the photo beside it, are how friends see them. Never over an
                // account that was already there (a sign-up with its email and password logs in to it).
                let shown = firstName.trimmingCharacters(in: .whitespaces)
                if error == nil, asksName, AccountForm.isNewAccount(signedInAs: auth.currentUsername, asked: u) {
                    signUpPhoto.handOver()
                    if !shown.isEmpty {
                        FirstRunName.keep(shown)
                        await FirstRunName.send()
                    }
                }
            }
            if error == nil { appleName.forget() }
            loading = false
            appleAtOnce = false
            if inviteWaits {
                inviteWaits = false
                if error != nil { applyPendingInvite() }
            }
        }
    }
}

#if DEBUG
extension LoginView {
    /// ScreenshotHarness only: the log in form after a failed try, with an email, a password and
    /// the server's answer already there.
    init(auth: AuthModel, failedLogInEmail: String, password: String, error: String) {
        self.auth = auth
        _email = State(initialValue: failedLogInEmail)
        _password = State(initialValue: password)
        _error = State(initialValue: error)
    }

    /// ScreenshotHarness only (`forgot-password`): the log in form with an email typed and
    /// "Forgot password?" tapped, so "Reset password" opens over it with that email.
    init(auth: AuthModel, resetEmail: String) {
        self.auth = auth
        _email = State(initialValue: resetEmail)
        _showReset = State(initialValue: true)
    }

    /// ScreenshotHarness and tests: just after Apple signed in someone Lore has no account for. On the
    /// name page, or on the form with `username` picked.
    init(auth: AuthModel, appleSignUp held: SupabaseAPI.AppleSignUp, username: String? = nil) {
        self.auth = auth
        asksName = true
        _pickedMode = State(initialValue: .signUp)
        _appleSignUp = State(initialValue: held)
        _firstName = State(initialValue: "Maya")
        _username = State(initialValue: username ?? "")
        _nameDone = State(initialValue: username != nil)
        let handles = FirstRunHandleModel { _ in true }
        handles.nameChanged("Maya")
        _handleModel = StateObject(wrappedValue: handles)
    }

    /// ScreenshotHarness only: the sign up form filled in with made-up values, with the 18+
    /// check's card on screen (`dialog`) or its under-18 line under the form (`error`). Apple's
    /// own sheet is system UI and can't be drawn here.
    init(auth: AuthModel, ageGateDialog dialog: AgeGateDialog?, error: String? = nil) {
        self.auth = auth
        _pickedMode = State(initialValue: .signUp)
        _email = State(initialValue: "maya@example.com")
        _username = State(initialValue: "maya.nights")
        _password = State(initialValue: "a-long-password")
        _error = State(initialValue: error)
        let gate = AgeGateModel()
        gate.showForScreenshot(dialog)
        _ageGate = StateObject(wrappedValue: gate)
    }
}

extension AgeGateModel {
    /// ScreenshotHarness only: puts a card on screen with nothing waiting for the answer.
    func showForScreenshot(_ next: AgeGateDialog?) { dialog = next }
}

extension ForgotPasswordView {
    /// ScreenshotHarness only (`forgot-password-sent`): "Reset password" after the link was sent.
    init(auth: AuthModel, sentTo email: String, isPresented: Binding<Bool>) {
        self.auth = auth
        _email = State(initialValue: email)
        _isPresented = isPresented
        _sent = State(initialValue: true)
    }
}
#endif

/// What to fix on the log in or sign up form before asking the server. Without this an empty
/// form went to Supabase, whose answer ("Anonymous sign-ins are disabled") means nothing to
/// someone who forgot a field. Each check returns one sentence for the first thing to fix, from
/// the top of the form down, or nil when the form can be sent.
enum AccountForm {
    /// Supabase Auth's own minimum.
    static let passwordMinimum = 6
    static let passwordHint = "At least \(passwordMinimum) characters."

    typealias Fields = (mode: LoginView.Mode, email: String, password: String)

    /// Log in ⇄ sign up (the link under the button, an invite link, a sign-up notice). The email
    /// carries over; the password never does. A log in for an account that doesn't exist, then
    /// "Sign up", used to keep the mistyped password, which became the new account's password
    /// without the person choosing it. Going back to log in drops a sign-up password the same
    /// way. Already on `target`: nothing changes.
    static func switching(to target: LoginView.Mode, from fields: Fields) -> Fields {
        target == fields.mode ? fields : (target, fields.email, "")
    }

    static func logInProblem(email: String, password: String) -> String? {
        if let problem = emailProblem(email) { return problem }
        return password.isEmpty ? "Enter your password." : nil
    }

    /// Open sign-up: there is no invite code to fill in.
    static func signUpProblem(email: String, username: String, password: String) -> String? {
        if let problem = emailProblem(email) { return problem }
        if let problem = usernameProblem(username) { return problem }
        if password.isEmpty { return "Choose a password." }
        if password.count < passwordMinimum { return "Use at least \(passwordMinimum) characters for your password." }
        return nil
    }

    /// All a sign-up with Apple has left to check.
    static func usernameProblem(_ username: String) -> String? {
        blank(username) ? "Choose a username." : nil
    }

    /// Whether Continue with Apple makes the new account without another tap: on Sign up, with a
    /// username picked. Not on a phone that has had an account: that may be the one they're after, so
    /// the form stays, with the question over its button (`HaveAccountCard`).
    static func finishesAppleAtOnce(_ mode: LoginView.Mode, username: String, hasHadAccount: Bool) -> Bool {
        mode == .signUp && usernameProblem(username) == nil && !hasHadAccount
    }

    /// The code sign-up sends: the one a friend's invite link brought, which credits that friend,
    /// or nil for someone who came on their own (a normal sign-up, no code needed).
    static func signUpCode(fromLink: String) -> String? {
        let code = fromLink.trimmingCharacters(in: .whitespacesAndNewlines)
        return code.isEmpty ? nil : code
    }

    /// Whether signing up made the account just signed in to: an email and password that already had
    /// one log in to it, with the username it has.
    static func isNewAccount(signedInAs username: String, asked: String) -> Bool {
        username.caseInsensitiveCompare(asked.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    /// Whether an invite link's code switches to Sign up. A link that just arrived does. One already
    /// answered doesn't do it again as a screen comes up: "Already on Lore? Log in" brings the log in
    /// form up, and it went straight back to Sign up, so someone with an account couldn't log in.
    static func inviteOpensSignUp(code: String, appeared: Bool, opened: Bool) -> Bool {
        signUpCode(fromLink: code) != nil && !(appeared && opened)
    }

    /// The button: "Log in", "Sign up", or "Sign up and get the night" when an invite link is
    /// holding the person's spot on a night.
    static func submitTitle(_ mode: LoginView.Mode, loading: Bool, holdsNight: Bool) -> String {
        switch mode {
        case .signIn: return loading ? "Logging in…" : "Log in"
        case .signUp: return loading ? "Signing up…" : (holdsNight ? "Sign up and get the night" : "Sign up")
        }
    }

    /// The link under the button, to the other form.
    static func switchTitle(_ mode: LoginView.Mode) -> String {
        mode == .signIn ? "Don't have an account? Sign up" : "Already on Lore? Log in"
    }

    private static func emailProblem(_ email: String) -> String? {
        if blank(email) { return "Enter your email." }
        return email.contains("@") ? nil : "That email address doesn't look right. Check it and try again."
    }

    private static func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Login → Forgot password? Emails a reset link. Tapping it on this phone opens the app
/// (`PasswordResetLink`), which shows `SetNewPasswordView`.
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
                        Button { isPresented = false } label: {
                            Text(sent ? "Done" : "Cancel")
                                .font(Theme.body).foregroundColor(Theme.textSecondary)
                                .minTapTarget(alignment: .trailing)
                        }
                    }
                    .padding(.top, Theme.spaceSM)

                    Text("Reset password")
                        .font(Theme.title).foregroundColor(Theme.text)
                        .padding(.top, Theme.spaceSM).padding(.bottom, Theme.spaceXS)
                    Text(sent
                         ? "If \(TextBreaks.wrappable(email)) has a Lore account, we sent a reset link to that address. Open the email on this phone and tap the link to choose a new password."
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
        .failureHaptic(error)
    }

    private func send() {
        guard !loading else { return }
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

    static let newLinkTitle = "Send a new link"

    var body: some View {
        Group {
            // In this same sheet, so it works over the log in screen and for someone signed in.
            // When the new link opens Lore, the password fields take its place.
            if auth.askingForNewResetLink {
                ForgotPasswordView(auth: auth, email: auth.lastResetEmail, isPresented: askingShown)
            } else {
                choosePassword
            }
        }
        .interactiveDismissDisabled()
        .failureHaptic(error)
    }

    /// Cancel or Done on "Reset password" closes the whole sheet.
    private var askingShown: Binding<Bool> {
        Binding(get: { auth.askingForNewResetLink },
                set: { shown in
                    guard !shown else { return }
                    Task { @MainActor in auth.cancelPasswordRecovery() }
                })
    }

    private var choosePassword: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Spacer()
                        Button { auth.cancelPasswordRecovery() } label: {
                            Text("Cancel")
                                .font(Theme.body).foregroundColor(Theme.textSecondary)
                                .minTapTarget(alignment: .trailing)
                        }
                    }
                    .padding(.top, Theme.spaceSM)

                    Text("Choose a new password")
                        .font(Theme.title).foregroundColor(Theme.text)
                        .padding(.top, Theme.spaceSM).padding(.bottom, 24)

                    if let linkError = auth.passwordRecoveryError {
                        Text(linkError)
                            .font(Theme.body).foregroundColor(Theme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                        if auth.resetCodeToRetry != nil {
                            PrimaryButton(title: loading ? "Checking…" : "Try again",
                                          disabled: loading) { retryLink() }
                                .padding(.top, 24)
                        } else {
                            PrimaryButton(title: Self.newLinkTitle) { auth.askForNewResetLink() }
                                .padding(.top, 24)
                        }
                    } else {
                        passwordField("New password", text: $password, hint: AccountForm.passwordHint)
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
    }

    /// `hint` goes under the box, where sign up has it.
    private func passwordField(_ label: String, text: Binding<String>, hint: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(label: label)
            SecureField("", text: text)
                .textContentType(.newPassword)
                // The field has no title of its own: VoiceOver names it by its visible label.
                .accessibilityLabel(label)
                .modifier(AppFieldBox())
            if let hint {
                Text(hint)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.bottom, 14)
    }

    /// The link's code got no answer (offline, server trouble): sends it again.
    private func retryLink() {
        guard !loading else { return }
        loading = true
        Task {
            await auth.retryPasswordResetLink()
            loading = false
        }
    }

    private func save() {
        guard !loading else { return }
        guard password.count >= 6 else { error = "Use at least 6 characters."; return }
        guard password == confirm else { error = "The two passwords don't match."; return }
        error = nil; loading = true
        Task {
            error = await auth.setNewPassword(password)
            loading = false
        }
    }
}

// MARK: - 18+ at sign up

/// Sign up's 18+ check: runs LoreCore's `AgeGate` with Apple's Declared Age Range sheet and
/// Lore's dialog (`AgeGateDialogView`). Only the band "18+" is kept, on this phone
/// (`AgeBandStore`). It's never shown, never sent to the server and never used for suggestions.
@MainActor
final class AgeGateModel: ObservableObject {
    /// The dialog on screen, if any.
    @Published private(set) var dialog: AgeGateDialog?
    private var pending: CheckedContinuation<AgeGateChoice, Never>?
    var store = AgeBandStore()
    /// Apple's sheet. Tests and screenshots can replace it.
    var ask: () async -> AgeGateAnswer = { await AgeGateModel.askSystem() }

    init() {
        #if DEBUG
        // Simulator journeys (`-LoreFakeServer`): Apple's sheet is system UI a UI test can't
        // answer reliably, so the gate goes straight to Lore's own "I'm 18 or older" card.
        if FakeServer.isActive { ask = { .unavailable } }
        #endif
    }

    func run() async -> AgeGateOutcome {
        await AgeGate.run(kept: store.band,
                          ask: { await self.ask() },
                          show: { await self.show($0) },
                          keep: { self.store.keep($0) })
    }

    /// A tap in the dialog.
    func choose(_ choice: AgeGateChoice) {
        dialog = nil
        let waiting = pending
        pending = nil
        waiting?.resume(returning: choice)
    }

    private func show(_ next: AgeGateDialog) async -> AgeGateChoice {
        // Never leave an earlier dialog waiting.
        pending?.resume(returning: .cancel)
        pending = nil
        return await withCheckedContinuation { continuation in
            pending = continuation
            dialog = next
        }
    }

    /// Asks the system for the age range with one gate, 18. Anything but a clear answer (iOS
    /// before 26, no Apple Account, the capability missing, any error) is `.unavailable`, and
    /// the gate falls back to "I'm 18 or older".
    static func askSystem() async -> AgeGateAnswer {
        #if canImport(DeclaredAgeRange)
        if #available(iOS 26.0, *) {
            guard let presenter = topViewController() else { return .unavailable }
            do {
                let response = try await AgeRangeService.shared.requestAgeRange(ageGates: AgeGate.minimumAge,
                                                                                in: presenter)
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

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

/// Lore's side of the 18+ check, after Apple's sheet: a solid card over the dimmed sign-up form,
/// like "Discard this night?" (iOS 26's own alert is see-through glass). Tapping the dimmed area
/// cancels. No new screen, and no birthday field.
/// - `askAgain` (after a first "Don't Share"): why Lore asks, "Share age range" (the sheet once
///   more) and "I'm 18 or older".
/// - `confirm` (the system can't answer, or a second decline): "I'm 18 or older" or Cancel.
struct AgeGateDialogView: View {
    let dialog: AgeGateDialog
    let onChoose: (AgeGateChoice) -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { onChoose(.cancel) }
                .accessibilityHidden(true)
            // At the largest sizes the card is taller than the screen, so it scrolls.
            ViewThatFits(in: .vertical) {
                card
                ScrollView { card }
                    .scrollBounceBehavior(.basedOnSize)
            }
            .padding(Theme.spaceLG)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { onChoose(.cancel) }
    }

    private var title: String { dialog == .askAgain ? AgeGate.askAgainTitle : AgeGate.confirmTitle }
    private var message: String { dialog == .askAgain ? AgeGate.askAgainMessage : AgeGate.confirmMessage }

    private var card: some View {
        VStack(alignment: .leading, spacing: Theme.spaceLG) {
            Text(title)
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: Theme.spaceSM) {
                switch dialog {
                case .askAgain:
                    PrimaryButton(title: AgeGate.shareAction) { onChoose(.shareAgeRange) }
                    outlined(AgeGate.confirmAction) { onChoose(.confirmAdult) }
                    outlined(AgeGate.cancelAction) { onChoose(.cancel) }
                case .confirm:
                    PrimaryButton(title: AgeGate.confirmAction) { onChoose(.confirmAdult) }
                    outlined(AgeGate.cancelAction) { onChoose(.cancel) }
                }
            }
        }
        .padding(Theme.spaceXL)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border))
    }

    /// The second button: the same height as `PrimaryButton`, outlined.
    private func outlined(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.text)
                .multilineTextAlignment(.center)
                .padding(.vertical, 15)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Theme.background)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.fieldBorder))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
