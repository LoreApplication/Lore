import SwiftUI
import AuthenticationServices
import PhotosUI
import UIKit
import LoreCore

// First run, steps 1 to 3 (mockup: first-run-v3): your name and username, before the account
// form; then, signed in, Make it yours and the nights in your photos. `FirstRunFlowView` runs 2
// to 6 as one cover. Nothing here closes or skips (Noah, Dec 22).

// MARK: - Where someone is

/// How far this account's first run got on this phone. iOS closes an app whose photo or contacts
/// access changes in Settings, so "I changed my mind" has to come back to the same step.
enum FirstRunStage: String {
    /// `follow`: "Who can follow you?" (FirstRunFollowView.swift).
    case style, nights, follow, permissions

    private static var key: String { "lore.firstRunStage.\(SupabaseAPI.shared.userId ?? "")" }
    static var saved: FirstRunStage {
        UserDefaults.standard.string(forKey: key).flatMap(FirstRunStage.init(rawValue:)) ?? .style
    }
    func save() { UserDefaults.standard.set(rawValue, forKey: Self.key) }
}

/// The name typed at sign-up, for step 2's card before the profile has loaded.
enum FirstRunName {
    private static var key: String { "lore.firstRunName.\(SupabaseAPI.shared.userId ?? "")" }
    /// The typed name hasn't reached Lore yet.
    private static var unsentKey: String { "lore.firstRunName.unsent.\(SupabaseAPI.shared.userId ?? "")" }
    static func keep(_ name: String) {
        UserDefaults.standard.set(name, forKey: key)
        UserDefaults.standard.set(true, forKey: unsentKey)
    }
    static var kept: String { UserDefaults.standard.string(forKey: key) ?? "" }

    /// Sends the typed name until it gets there: at sign-up, on each step after, and at launch.
    static func send(save: (String) async throws -> Void = { try await SupabaseAPI.shared.setDisplayNameIfNone($0) }) async {
        let name = kept, unsent = unsentKey
        guard !name.isEmpty, UserDefaults.standard.bool(forKey: unsent) else { return }
        do {
            try await save(name)
            UserDefaults.standard.removeObject(forKey: unsent)
        } catch {
            // Offline, say: still unsent, so the next try has it.
        }
    }
}

/// Found nights waiting for a take, on this phone per account (`FoundNights`).
struct FoundNightsStore {
    var defaults: UserDefaults = .standard
    var userId: () -> String? = { SupabaseAPI.shared.userId }

    func save(_ found: FoundNights) {
        guard let key = FoundNights.key(userId: userId()) else { return }
        defaults.set(found.dates, forKey: key)
    }

    /// The ones still waiting, given the nights logged since.
    func waiting(logged: Set<String>) -> FoundNights {
        guard let key = FoundNights.key(userId: userId()) else { return FoundNights(dates: []) }
        return FoundNights(dates: defaults.stringArray(forKey: key) ?? [])
            .waiting(logged: logged, skipped: SkippedNightStore(defaults: defaults, userId: userId).dates)
    }

    /// Added, set aside and taken off, together.
    var shelf: FoundNightsShelf {
        guard let key = FoundNights.key(userId: userId()),
              let laterKey = FoundNightsShelf.laterKey(userId: userId()) else { return FoundNightsShelf() }
        return FoundNightsShelf(added: defaults.stringArray(forKey: key) ?? [],
                                later: defaults.stringArray(forKey: laterKey),
                                removed: SkippedNightStore(defaults: defaults, userId: userId).dates)
    }

    /// What your own profile offers after "Start fresh".
    func offer(logged: Set<String>) -> PastNightsOffer { shelf.offer(logged: logged) }

    func change(_ edit: (inout FoundNightsShelf) -> Void) {
        guard let key = FoundNights.key(userId: userId()),
              let laterKey = FoundNightsShelf.laterKey(userId: userId()) else { return }
        var next = shelf
        edit(&next)
        if next.added.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(next.added, forKey: key) }
        if let later = next.later { defaults.set(later, forKey: laterKey) } else { defaults.removeObject(forKey: laterKey) }
        // Taken off is the same as skipped in Add past nights, so "Rank a few" doesn't offer it
        // again, and "Show skipped nights again" there still can.
        let skipped = SkippedNightStore(defaults: defaults, userId: userId)
        for date in next.removed.subtracting(skipped.dates) { skipped.add(date) }
    }
}

// MARK: - Shared pieces

/// Back (when there is one) and the six progress dots. Opened again from the profile there are no
/// steps: a Close instead.
private struct FirstRunTopBar: View {
    let step: Int?
    var steps = PermissionStep.totalSteps
    var onBack: (() -> Void)? = nil
    var onClose: (() -> Void)? = nil
    var onLogIn: (() -> Void)? = nil

    var body: some View {
        ZStack {
            if let step { dots(step) }
            if let onBack {
                button("chevron.left", "Back", action: onBack).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let onClose {
                button("xmark", "Close", action: onClose).frame(maxWidth: .infinity, alignment: .trailing)
            }
            if let onLogIn {
                Button(action: onLogIn) {
                    Text(SimpleStartCopy.logIn).font(.system(.subheadline, weight: .semibold)).foregroundColor(PermStyle.text2)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(minWidth: 52, maxWidth: 110, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
                }
                .buttonStyle(PermPress(scale: 1))
                .accessibilityLabel(AccountForm.switchTitle(.signUp))
                .accessibilityIdentifier("firstRun.logIn")
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(height: 48)
        .padding(.horizontal, 16)
    }

    private func dots(_ step: Int) -> some View {
        HStack(spacing: 7) {
            ForEach(1...steps, id: \.self) { i in
                Capsule()
                    .fill(i == step ? AnyShapeStyle(PermStyle.gradient)
                          : i < step ? AnyShapeStyle(PermStyle.text) : AnyShapeStyle(PermStyle.text2.opacity(0.38)))
                    .frame(width: i == step ? 22 : 7, height: 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step) of \(steps)")
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .bold))
                .foregroundColor(PermStyle.text)
                .frame(width: 44, height: 44).background(Circle().fill(PermStyle.fill))
        }
        .buttonStyle(PermPress(scale: 0.92))
        .accessibilityLabel(label)
    }
}

/// The gradient button, as wide as the page, with type that grows.
struct FirstRunButton: View {
    let title: String
    var disabled = false
    var identifier = "firstRun.next"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(.body, weight: .bold))
                .foregroundColor(disabled ? PermStyle.text2 : PermStyle.ink)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 58)
                .background {
                    if disabled {
                        Capsule().fill(PermStyle.fill)
                    } else {
                        Capsule().fill(PermStyle.gradient).shadow(color: PermStyle.g1.opacity(0.26), radius: 14, y: 10)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PermPress(scale: 0.97))
        .disabled(disabled)
        .accessibilityIdentifier(identifier)
    }
}

struct FirstRunQuietButton: View {
    let title: String
    var identifier = "firstRun.quiet"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(.subheadline, weight: .semibold)).foregroundColor(PermStyle.text2)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PermPress(scale: 1))
        .accessibilityIdentifier(identifier)
    }
}

struct FirstRunHeader: View {
    var overline: String? = nil
    let title: String
    /// One line under the title, over `detail`.
    var line: String? = nil
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let overline {
                Text(overline).font(Facelift.Fonts.mono(12, relativeTo: .caption)).foregroundColor(PermStyle.check)
            }
            Text(title)
                .font(Facelift.Fonts.card(33, relativeTo: .largeTitle)).tracking(-0.5)
                .foregroundColor(PermStyle.text)
                .accessibilityAddTraits(.isHeader)
            if let line {
                Text(line).font(.system(.body)).foregroundColor(PermStyle.text)
            }
            if let detail {
                Text(detail).font(Facelift.Fonts.mono(13, relativeTo: .footnote)).foregroundColor(PermStyle.text2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A step's page: the dots, the content, and its buttons under it (after it, scrolling, at the
/// accessibility sizes, so a button never covers a word).
struct FirstRunPage<Content: View, Actions: View>: View {
    let step: Int?
    var steps = PermissionStep.totalSteps
    var onBack: (() -> Void)? = nil
    var onClose: (() -> Void)? = nil
    /// "Log in", at the top of the name page when the account is made there.
    var onLogIn: (() -> Void)? = nil
    /// Behind the page, from the top of the screen.
    var backdrop: AnyView? = nil
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            FirstRunTopBar(step: step, steps: steps, onBack: onBack, onClose: onClose, onLogIn: onLogIn)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    content()
                    if typeSize.isAccessibilitySize { VStack(spacing: 4) { actions() } }
                }
                .padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            if !typeSize.isAccessibilitySize {
                VStack(spacing: 4) { actions() }
                    .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 12)
            }
        }
        .background {
            ZStack(alignment: .top) {
                PermStyle.bg
                Ellipse().fill(PermStyle.gradient).frame(width: 560, height: 460).blur(radius: 70)
                    .opacity(0.14).offset(y: -260)
                if let backdrop { backdrop }
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
        }
    }
}

// MARK: - 1 · You

/// The username under the name: fills itself in with the first free one, and checks what's typed.
@MainActor
final class FirstRunHandleModel: ObservableObject {
    @Published private(set) var handle: String
    @Published private(set) var state: FirstRunHandle.State = .empty
    /// Free ones to tap when the typed one is taken.
    @Published private(set) var suggestions: [String] = []
    /// Typed by hand: the name stops changing it.
    private(set) var edited = false
    /// True, false, or nil when it couldn't ask.
    private let isFree: (String) async -> Bool?
    private let pause: UInt64
    /// Edit profile only says whether a name is free: no others to tap, no buzz.
    private let suggests: Bool
    private var check: Task<Void, Never>?

    init(handle: String = "", pause: UInt64 = 380_000_000, suggests: Bool = true,
         isFree: @escaping (String) async -> Bool?) {
        self.suggests = suggests
        self.handle = handle
        self.pause = pause
        self.isFree = isFree
    }

    func nameChanged(_ name: String) {
        guard !edited else { return }
        let options = FirstRunHandle.candidates(for: name)
        let wanted = FirstRunHandle.slug(name)
        handle = options.first ?? wanted
        suggestions = []
        guard !options.isEmpty else {
            check?.cancel()
            state = wanted.isEmpty ? .empty : .short
            return
        }
        run { [isFree] in
            for option in options {
                guard let free = await isFree(option) else { return (option, .unknown, []) }
                // "@al's taken" only when it was asked about: two letters are too short to ask.
                let taken = option != wanted && wanted.count >= FirstRunHandle.minLength
                if free { return (option, .free(insteadOf: taken ? wanted : nil), []) }
            }
            return (options[0], .taken, [])
        }
    }

    func typed(_ raw: String) {
        let next = FirstRunHandle.slug(raw)
        guard next != handle || raw != next else { return }
        edited = true
        handle = next
        suggestions = []
        guard next.count >= FirstRunHandle.minLength else {
            check?.cancel()
            state = next.isEmpty ? .empty : .short
            return
        }
        lookUp(next)
    }

    /// Back from the account form to change it: asked again, as it may be why sign-up said no.
    func recheck() {
        guard handle.count >= FirstRunHandle.minLength else { return }
        suggestions = []
        lookUp(handle)
    }

    private func lookUp(_ next: String) {
        run { [isFree, suggests] in
            guard let free = await isFree(next) else { return (next, .unknown, []) }
            if free { return (next, .free(insteadOf: nil), []) }
            guard suggests else { return (next, .taken, []) }
            var others: [String] = []
            for option in FirstRunHandle.candidates(for: next).dropFirst() where others.count < 3 {
                if await isFree(option) == true { others.append(option) }
            }
            return (next, .taken, others)
        }
    }

    private func run(_ work: @escaping () async -> (String, FirstRunHandle.State, [String])) {
        check?.cancel()
        state = .checking
        let pause = pause
        check = Task { [weak self] in
            try? await Task.sleep(nanoseconds: pause)
            guard !Task.isCancelled else { return }
            let (handle, state, suggestions) = await work()
            guard !Task.isCancelled, let self else { return }
            self.handle = handle
            self.state = state
            self.suggestions = suggestions
            if case .free = state, self.suggests { OnboardingHaptics.play(.saved) }
        }
    }

    /// Tests: until the check that's out is done.
    func settle() async { await check?.value }
}

/// Making the account on the name page (`LaunchFlags.simpleSignUp`): Apple's button, or an email.
struct FirstRunAccount {
    let appleButton: AnyView
    /// It's being made.
    let isBusy: Bool
    let problem: String?
    let onEmail: () -> Void
}

/// "What do your friends call you?" The username appears as you type.
struct FirstRunNameView: View {
    @Binding var name: String
    @ObservedObject var model: FirstRunHandleModel
    @ObservedObject var photo: SignUpPhoto
    /// "Noah added you to WV Holiday Bar Crawl", from an invite link.
    var invited: InvitedNight? = nil
    /// Signed in with Apple, and Lore has no account for it: asks about one first (`HaveAccountCard`),
    /// in place of the quiet "Already on Lore?" at the bottom. The name is optional then.
    var asksAboutAccount = false
    /// Nil: the account form comes after this page.
    var account: FirstRunAccount? = nil
    let onContinue: () -> Void
    let onLogIn: () -> Void
    @FocusState private var focused: Bool
    @State private var picking = false
    @State private var photoItem: PhotosPickerItem?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var ready: Bool {
        FirstRunHandle.canGoOn(name: name, needsName: !asksAboutAccount, state: model.state)
    }

    var body: some View {
        FirstRunPage(step: 1, steps: account == nil ? PermissionStep.totalSteps : SimpleStart.steps,
                     onLogIn: account == nil || asksAboutAccount ? nil : onLogIn) {
            if asksAboutAccount { HaveAccountCard(onLogIn: onLogIn) }
            if let invited { InvitedNightCard(night: invited) }
            VStack(alignment: .leading, spacing: 8) {
                question
                TextField(FirstRunCopy.namePlaceholder, text: $name)
                    .font(Facelift.Fonts.serif(44, relativeTo: .largeTitle))
                    .foregroundColor(PermStyle.text)
                    .textContentType(.givenName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.continue)
                    .focused($focused)
                    .onSubmit { if ready { onContinue() } }
                    .accessibilityIdentifier("firstRun.name")
                line
            }
            VStack(alignment: .leading, spacing: 10) {
                handleField
                Text(FirstRunHandle.note(model.state, handle: model.handle,
                                         // With no name to fill it in, it says to pick one.
                                         named: asksAboutAccount || !name.trimmingCharacters(in: .whitespaces).isEmpty))
                    .font(Facelift.Fonts.mono(12, relativeTo: .caption)).foregroundColor(PermStyle.text2)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.suggestions.isEmpty {
                    WrapHStack(spacing: 8) {
                        ForEach(model.suggestions, id: \.self) { s in
                            PermPill(title: "@\(s)") { model.typed(s) }
                        }
                    }
                }
            }
        } actions: {
            if let account {
                accountActions(account)
            } else {
                FirstRunButton(title: FirstRunCopy.continueAction, disabled: !ready, action: onContinue)
                if !asksAboutAccount {
                    FirstRunQuietButton(title: AccountForm.switchTitle(.signUp), identifier: "firstRun.logIn", action: onLogIn)
                }
            }
        }
        // The name on screen is the one being sent.
        .disabled(account?.isBusy == true)
        .photosPicker(isPresented: $picking, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            photo.pick { try? await item.loadTransferable(type: Data.self) }
        }
        .onChange(of: name) { _, next in
            if next.count > 40 { name = String(next.prefix(40)) }
            model.nameChanged(next)
        }
        .task {
            // Not in onAppear: this is the first screen after launch, and a keyboard asked for
            // while the page is still being placed can come up over Continue without moving it.
            guard name.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled, !picking { focused = true }
        }
    }

    /// Apple's button, or an email. Apple knows whether they're new, so its button never waits for a name.
    @ViewBuilder private func accountActions(_ account: FirstRunAccount) -> some View {
        if account.isBusy { LineLoader().padding(.bottom, 4) }
        if let problem = account.problem {
            Text(problem).font(.system(.subheadline)).foregroundColor(PermStyle.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 6)
                .accessibilityIdentifier("firstRun.problem")
        }
        if asksAboutAccount {
            FirstRunButton(title: FirstRunCopy.continueAction, disabled: !ready, action: onContinue)
        } else {
            account.appleButton
            FirstRunQuietButton(title: SimpleStartCopy.email, identifier: "firstRun.email", action: account.onEmail)
                .disabled(!ready)
                .opacity(ready ? 1 : 0.5)
        }
        // App Review guideline 1.2: people agree to the terms before they can post anything.
        Text(LocalizedStringKey(SimpleStartCopy.terms))
            .font(.system(.caption)).foregroundColor(PermStyle.text2).tint(PermStyle.text)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    /// Your face beside the question, where it was one line: with the keyboard up the name and the
    /// username still fit under it.
    private var question: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 16))
        let action = FirstRunCopy.photoAction(hasPhoto: photo.image != nil, failed: photo.failed)
        return layout {
            Button { picking = true } label: {
                SignUpFace(name: name, image: photo.image, isLoading: photo.isLoading).contentShape(Circle())
            }
            .buttonStyle(PermPress(scale: 0.96))
            // The words beside it do the same.
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(asksAboutAccount ? FirstRunCopy.namePromptOptional : FirstRunCopy.namePrompt)
                    .font(Facelift.Fonts.mono(13, relativeTo: .footnote)).foregroundColor(PermStyle.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Button { picking = true } label: {
                    Text(action).font(.system(.subheadline, weight: .semibold)).foregroundColor(PermStyle.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PermPress(scale: 0.96))
                .accessibilityIdentifier("firstRun.photo")
            }
        }
    }

    /// The line under the name, in color as it fills.
    private var line: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(PermStyle.line)
                Capsule().fill(PermStyle.gradient)
                    .frame(width: geo.size.width * min(1, CGFloat(name.count) / 8))
                    .animation(.easeOut(duration: 0.25), value: name.count)
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }

    private var handleField: some View {
        HStack(spacing: 2) {
            Text("@").foregroundColor(PermStyle.text2).accessibilityHidden(true)
            TextField("yourname", text: Binding(get: { model.handle }, set: { model.typed($0) }))
                .foregroundColor(PermStyle.text)
                // A public handle, not the login's user name (`LoginView.usernameInput`).
                .textContentType(.nickname)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .accessibilityLabel("Username")
            switch model.state {
            case .checking: ProgressView()
            case .free:
                Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)).foregroundColor(PermStyle.ink)
                    .frame(width: 24, height: 24).background(Circle().fill(PermStyle.gradient))
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("Free")
            default: EmptyView()
            }
        }
        .font(.system(.title3, weight: .semibold))
        .padding(.horizontal, 18)
        .frame(minHeight: 56)
        .background(Capsule().fill(PermStyle.card))
        .overlay(Capsule().strokeBorder(PermStyle.line))
        .animation(.spring(duration: 0.35, bounce: 0.4), value: model.state)
    }
}

// MARK: - 2 · Make it yours

/// Your profile header, live, over the name fonts and the colors.
struct FirstRunStyleView: View {
    let name: String
    let handle: String
    let onDone: () -> Void
    @AppStorage(NameFontPicker.storageKey) private var fontRaw = NameFontChoice.standard.rawValue
    @AppStorage(ProfileAccentPicker.storageKey) private var accentRaw = ProfileAccent.standard.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var bounce = false
    @ObservedObject private var ownPhoto = OwnPhoto.shared

    private var font: NameFontChoice { NameFontChoice.decode(fontRaw) }
    private var accent: ProfileAccent { ProfileAccent.decode(accentRaw) }
    private var shownName: String { NameFontCopy.previewName(displayName: name, username: handle) }

    var body: some View {
        FirstRunPage(step: 2) {
            FirstRunHeader(title: FirstRunCopy.styleTitle, line: FirstRunCopy.styleLine)
            card
            VStack(alignment: .leading, spacing: 10) {
                label("name font")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                         count: typeSize.isAccessibilitySize ? 1 : 3), spacing: 10) {
                    ForEach(NameFontChoice.allCases) { option($0) }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                label("color · \(accent.label)")
                ProfileAccentPicker()
            }
        } actions: {
            FirstRunButton(title: FirstRunCopy.styleAction, action: onDone)
        }
        .onChange(of: accentRaw) { _, _ in OnboardingHaptics.play(.chip) }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(Facelift.Fonts.mono(12, relativeTo: .caption)).foregroundColor(PermStyle.text2)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(String(shownName.prefix(1)).uppercased())
                .font(Facelift.Fonts.name(font, size: 22, relativeTo: .title3))
                .foregroundColor(.white)
                .frame(width: 46, height: 46).background(Circle().fill(PermStyle.ink))
                .overlay {
                    if let image = ownPhoto.image {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: 46, height: 46).clipShape(Circle())
                    }
                }
            Spacer(minLength: 14)
            Text(shownName)
                .font(Facelift.Fonts.name(font, size: 48, relativeTo: .largeTitle))
                .foregroundColor(PermStyle.ink)
                .lineLimit(1).minimumScaleFactor(0.45)
                .padding(.trailing, 6)
                .scaleEffect(bounce ? 1.07 : 1, anchor: .leading)
            Text("@\(handle)")
                .font(Facelift.Fonts.mono(13, relativeTo: .footnote)).foregroundColor(PermStyle.ink.opacity(0.72))
                .lineLimit(1)
        }
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 196, alignment: .leading)
        .background { ProfileTileGround(accent: accent) }
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your profile: \(shownName), \(font.label), \(accent.label)")
    }

    private func option(_ choice: NameFontChoice) -> some View {
        let on = choice == font
        return Button { pick(choice) } label: {
            VStack(spacing: 6) {
                Text(shownName)
                    .font(Facelift.Fonts.name(choice, size: 24, relativeTo: .title3))
                    .foregroundColor(PermStyle.text)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.trailing, choice.isItalic ? 3 : 0)
                label(choice.label)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 74)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(PermStyle.fill))
            .overlay {
                if on {
                    RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(PermStyle.gradient, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PermPress(scale: 0.95))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(choice.label)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func pick(_ choice: NameFontChoice) {
        guard choice != font else { return }
        fontRaw = choice.rawValue
        OnboardingHaptics.play(.chip)
        guard !reduceMotion, !MotionEnv.still else { return }
        bounce = true
        withAnimation(.spring(duration: 0.42, bounce: 0.5)) { bounce = false }
    }
}

/// The four header colors. Kept on this phone for this account as soon as one is tapped; the
/// profile header reads the same key.
struct ProfileAccentPicker: View {
    static var storageKey: String {
        ProfileAccent.key(userId: SupabaseAPI.shared.userId) ?? "lore.profileAccent.signedOut"
    }
    @AppStorage(ProfileAccentPicker.storageKey) private var raw = ProfileAccent.standard.rawValue

    var body: some View {
        HStack(spacing: 14) {
            ForEach(ProfileAccent.allCases) { accent in
                let on = accent == ProfileAccent.decode(raw)
                Button { raw = accent.rawValue } label: {
                    Circle()
                        .fill(LinearGradient(colors: accent.colors.dropFirst().map { PermStyle.hexColor($0) },
                                             startPoint: PermStyle.start120, endPoint: PermStyle.end120))
                        .frame(width: 44, height: 44)
                        .overlay { if on { Circle().strokeBorder(PermStyle.text, lineWidth: 2).padding(-5) } }
                        .contentShape(Circle())
                }
                .buttonStyle(PermPress(scale: 0.92))
                .accessibilityLabel(accent.label)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(5)
    }
}

// MARK: - 3 · Your nights

@MainActor
final class FirstRunNightsModel: ObservableObject {
    enum Phase: Equatable { case ask, scanning, found, refused }

    @Published private(set) var phase: Phase
    @Published private(set) var nights: [SuggestedNight] = []
    /// Which of them are kept, taken off and showing.
    @Published private(set) var list = FoundNightsList(found: [])
    /// Counts up through the nights found.
    @Published private(set) var counted = 0
    /// iOS is asking about photos.
    @Published private(set) var asking = false
    var added: Bool { list.isAdded }
    /// Not while it looks, nor once the nights are added: the next step is on its way then, and
    /// going back to step 2 was overtaken by it a second later.
    var canGoBack: Bool { !fromProfile && !asking && phase != .scanning && !added }
    /// What the profile's row offered. Nil at sign-up.
    let offer: PastNightsOffer?
    var fromProfile: Bool { offer != nil }
    /// Opened on nights that were found before.
    var opensWaiting: Bool {
        if case .waiting? = offer { return true }
        return false
    }
    private let photos: ImportPhotoReading
    private let store: FoundNightsStore
    private let now: () -> Date
    /// Between two ticks of the count. Zero in tests.
    private let tick: UInt64
    private var started = false
    var loggedDates: () -> Set<String> = { [] }
    /// Asks Apple Maps whether a spot was a night venue (`NightVenueLookup`). Nil: not asked (tests
    /// and screenshots).
    var venues: (@Sendable (VenueCheck) async -> Bool?)?

    init(photos: ImportPhotoReading = PhotoLibraryReader(), store: FoundNightsStore = FoundNightsStore(),
         now: @escaping () -> Date = Date.init, tick: UInt64 = 95_000_000, offer: PastNightsOffer? = nil) {
        self.photos = photos
        self.store = store
        self.now = now
        self.tick = tick
        self.offer = offer
        if case .waiting(let found)? = offer {
            phase = .scanning
            counted = found.dates.count
        } else {
            phase = .ask
        }
    }

    /// From the profile: opens the nights that wait, or looks when iOS has nothing to ask.
    func start() async {
        guard !started, let offer else { return }
        started = true
        switch offer {
        case .none: break
        // The page says what a look does before iOS asks about photos.
        case .notLooked: if photos.access != .notAsked { await find() }
        case .waiting(let found): await open(found.dates)
        }
    }

    func find() async {
        guard !asking, phase == .ask || phase == .refused else { return }
        asking = true
        let access = await photos.requestAccess()
        asking = false
        guard access.canRead else { phase = .refused; return }
        phase = .scanning
        let end = now()
        let start = Calendar.current.date(byAdding: .month, value: -FirstRunCopy.monthsBack, to: end) ?? end
        let taken = await photos.photos(from: start, to: end)
        // One taken off stays off. From the profile, the ones already added have their own row.
        let shelf = store.shelf
        let excluded = loggedDates().union(shelf.removed).union(fromProfile ? shelf.added : [])
        let found = await Task.detached(priority: .userInitiated) {
            findNights(photos: taken, events: [], excludedDates: excluded, now: end)
        }.value
        nights = await found.settled(ask: venues ?? { _ in nil })
        list = FoundNightsList(found: nights.map(\.date))
        while counted < nights.count {
            // A long list doesn't hold anyone up: the count speeds through it.
            if tick > 0 { try? await Task.sleep(nanoseconds: tick * 14 / UInt64(max(14, nights.count))) }
            counted += 1
            OnboardingHaptics.play(.chip)
        }
        if tick > 0 { try? await Task.sleep(nanoseconds: 450_000_000) }
        phase = .found
    }

    /// The nights set aside, with their photos when Lore can still read them. Never asks for photos.
    private func open(_ dates: [String]) async {
        var known: [String: SuggestedNight] = [:]
        if photos.access.canRead, let oldest = dates.min(), let start = storedDayDate(oldest) {
            let end = now()
            let taken = await photos.photos(from: start, to: end)
            let found = await Task.detached(priority: .userInitiated) {
                findNights(photos: taken, events: [], excludedDates: [], now: end)
            }.value
            for night in found.nights + found.maybes.map(\.night) { known[night.date] = night }
        }
        nights = dates.map { known[$0] ?? SuggestedNight(date: $0, stops: []) }
        list = FoundNightsList(found: dates)
        phase = .found
    }

    /// Back from Settings, where photos may have been turned on.
    func refresh() async {
        if phase == .refused, photos.access.canRead { await find() }
    }

    func remove(_ date: String) {
        list.remove(date)
        OnboardingHaptics.play(.chip)
    }

    func undo() {
        list.undo()
        OnboardingHaptics.play(.chip)
    }

    func showAll() { list.showAll() }

    /// "Add 11 nights": they wait on this phone as "Not ranked yet". Nothing goes to Lore.
    func addNights() {
        guard phase == .found, !added, !list.kept.isEmpty else { return }
        store.change { $0.add(list) }
        list.markAdded()
        OnboardingHaptics.play(.saved)
    }

    /// On without adding any. What was found, or the look itself, waits on the profile.
    func startFresh() {
        guard !asking, !added else { return }
        switch phase {
        case .ask, .refused: store.change { $0.startFresh() }
        case .found: store.change { $0.setAside(list) }
        case .scanning: break
        }
    }

    /// Back to step 2: the ones taken off stay off when the photos are looked at again.
    func wentBack() {
        guard canGoBack, phase == .found else { return }
        store.change { $0.takeOff(list) }
    }

    /// The profile's sheet closed, by its x or a swipe: the ones left wait there, the ones taken
    /// off don't come back. Closed before a look, nothing changes.
    func closed() {
        guard fromProfile, phase == .found else { return }
        startFresh()
    }
}

struct FirstRunNightsView: View {
    @StateObject private var model: FirstRunNightsModel
    let images: ImportPhotoImages
    /// A few words about New Year's Eve, December 31 to January 7 (`NewYearsEveOnboarding`).
    private let newYears: NewYearsEveOnboarding.Words?
    let onBack: () -> Void
    let onDone: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// VoiceOver goes to Undo when a night is taken off.
    @AccessibilityFocusState private var undoFocus: String?

    init(model: @autoclosure @escaping () -> FirstRunNightsModel, images: ImportPhotoImages = PhotoLibraryImages(),
         now: Date = NewYearsClock.now(), onBack: @escaping () -> Void, onDone: @escaping () -> Void) {
        _model = StateObject(wrappedValue: model())
        self.images = images
        newYears = NewYearsEveOnboarding.photosStep(now: now, calendar: .current)
        self.onBack = onBack
        self.onDone = onDone
    }

    private var motion: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.48, bounce: 0.3)
    }

    var body: some View {
        FirstRunPage(step: model.fromProfile ? nil : 3, onBack: model.canGoBack ? goBack : nil,
                     onClose: model.fromProfile ? onDone : nil) {
            switch model.phase {
            case .ask: ask
            case .scanning: scanning
            case .found: found
            case .refused: refused
            }
        } actions: {
            actions
        }
        .animation(motion, value: model.phase)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refresh() } }
        }
        .task { await model.start() }
        .onDisappear { model.closed() }
    }

    @ViewBuilder private var actions: some View {
        switch model.phase {
        case .ask:
            FirstRunButton(title: FirstRunCopy.nightsAction) { Task { await model.find() } }
                .disabled(model.asking)
            if !model.fromProfile {
                FirstRunQuietButton(title: FirstRunCopy.startFresh, identifier: "firstRun.startFresh", action: startFresh)
                    .disabled(model.asking)
            }
        case .scanning:
            EmptyView()
        case .found:
            FirstRunButton(title: FirstRunCopy.foundAction(model.list, fromProfile: model.fromProfile),
                           disabled: model.added) {
                if model.list.kept.isEmpty { startFresh() } else { addNights() }
            }
            if !model.fromProfile, !model.nights.isEmpty {
                // Keeps its place when it has nothing to say, so the main button doesn't move.
                let hidden = model.added || model.list.kept.isEmpty
                FirstRunQuietButton(title: FirstRunCopy.startFresh, identifier: "firstRun.startFresh", action: startFresh)
                    .opacity(hidden ? 0 : 1)
                    .disabled(hidden)
                    .accessibilityHidden(hidden)
            }
        case .refused:
            FirstRunButton(title: PermissionStepsCopy.changedMind, identifier: "firstRun.changedMind") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            if !model.fromProfile {
                FirstRunQuietButton(title: PermissionStepsCopy.goOnWithout, action: startFresh)
            }
        }
    }

    private func goBack() {
        model.wentBack()
        onBack()
    }

    private func startFresh() {
        model.startFresh()
        onDone()
    }

    private func addNights() {
        model.addNights()
        Task {
            // Long enough to see each one get its mark.
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            onDone()
        }
    }

    private static let lit: Set<Int> = [2, 5, 8, 15]

    @ViewBuilder private var ask: some View {
        let words = model.fromProfile ? nil : newYears
        FirstRunHeader(overline: words?.overline, title: words?.title ?? FirstRunCopy.nightsTitle,
                       line: [words?.line, FirstRunCopy.nightsLine].compactMap { $0 }.joined(separator: " "))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 2) {
            ForEach(0..<16, id: \.self) { i in
                IntroNightLights(index: i)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { if Self.lit.contains(i) { Rectangle().strokeBorder(PermStyle.g1, lineWidth: 3) } }
                    .overlay(alignment: .bottom) {
                        if Self.lit.contains(i) {
                            Text("a night").font(.system(size: 11, weight: .bold)).foregroundColor(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(Color.black.opacity(0.66)))
                                .padding(.bottom, 6)
                        }
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .dynamicTypeSize(.large)
        .accessibilityHidden(true)
    }

    private var scanning: some View {
        VStack(spacing: 16) {
            Text("\(model.counted)")
                .font(Facelift.Fonts.card(120, relativeTo: .largeTitle))
                .foregroundStyle(PermStyle.gradient)
                .contentTransition(.numericText(value: Double(model.counted)))
                .animation(.easeOut(duration: 0.12), value: model.counted)
            Text(model.opensWaiting ? "Getting your nights…" : "Looking back \(FirstRunCopy.monthsBack) months…")
                .font(Facelift.Fonts.mono(13, relativeTo: .footnote)).foregroundColor(PermStyle.text2)
        }
        .frame(maxWidth: .infinity, minHeight: 420)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Looking for your nights")
    }

    @ViewBuilder private var found: some View {
        FirstRunHeader(title: FirstRunCopy.foundTitle(model.list), line: model.list.kept.isEmpty ? nil : FirstRunCopy.foundNote,
                       detail: FirstRunCopy.foundSubtitle(model.list, later: model.opensWaiting))
        // Lazy: See all can be months of nights, each with a photo to load.
        LazyVStack(spacing: 14) {
            ForEach(model.list.rows) { row in
                foundRow(row).transition(.opacity)
            }
            if model.list.hidesSome {
                Button { model.showAll() } label: {
                    Text(FirstRunCopy.seeAll(model.list.kept.count))
                        .font(.system(.footnote, weight: .bold)).foregroundColor(PermStyle.text)
                        .padding(.horizontal, 14).padding(.vertical, 7).background(Capsule().fill(PermStyle.fill))
                        .frame(minWidth: 88, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PermPress(scale: 0.95))
                .accessibilityIdentifier("firstRun.seeAll")
            }
        }
        .animation(motion, value: model.list)
    }

    @ViewBuilder private func foundRow(_ row: FoundNightsList.Row) -> some View {
        switch row {
        case .night(let date):
            if let i = model.nights.firstIndex(where: { $0.date == date }) {
                FoundNightCard(night: model.nights[i], index: i, marked: model.added, images: images) { remove(date) }
            }
        case .removed(let date):
            let name = FoundNightName(date: date)
            HStack(spacing: 8) {
                Text(FirstRunCopy.removed(name))
                    .font(Facelift.Fonts.mono(12, relativeTo: .caption)).foregroundColor(PermStyle.text2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { model.undo() } label: {
                    Text(FirstRunCopy.undo).font(.system(.subheadline, weight: .bold)).foregroundColor(PermStyle.text)
                        .frame(minWidth: 56, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PermPress(scale: 0.95))
                .accessibilityLabel(FirstRunCopy.undoLabel(name))
                .accessibilityIdentifier("firstRun.undo")
                .accessibilityFocused($undoFocus, equals: date)
            }
            .padding(.leading, 18).padding(.trailing, 8)
        }
    }

    private func remove(_ date: String) {
        model.remove(date)
        Task {
            // Once Undo is on screen.
            try? await Task.sleep(nanoseconds: 100_000_000)
            undoFocus = date
        }
    }

    @ViewBuilder private var refused: some View {
        FirstRunHeader(title: FirstRunCopy.nightsLaterTitle, detail: FirstRunCopy.nightsLaterSubtitle)
        VStack(alignment: .leading, spacing: 18) {
            ForEach(FirstRunCopy.nightsLaterRows.indices, id: \.self) { i in
                let row = FirstRunCopy.nightsLaterRows[i]
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: ["photo.on.rectangle", "mappin"][i])
                        .font(.system(size: 17, weight: .semibold)).foregroundColor(PermStyle.text)
                        .frame(width: 44, height: 44).background(Circle().fill(PermStyle.fill))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(.system(.body, weight: .semibold)).foregroundColor(PermStyle.text)
                        Text(row.detail).font(.system(.subheadline)).foregroundColor(PermStyle.text2)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A night the scan found: its first photo, the day and an x, then "Not ranked yet" once it's added.
private struct FoundNightCard: View {
    let night: SuggestedNight
    let index: Int
    let marked: Bool
    let images: ImportPhotoImages
    let onRemove: () -> Void
    @State private var photo: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func detail(_ name: FoundNightName) -> String {
        let stops = night.stops.count
        // Opened later, with its photos gone, a night has no stops to count.
        return stops == 0 ? name.day : name.day + " · \(stops) stop\(stops == 1 ? "" : "s")"
    }

    var body: some View {
        let name = FoundNightName(date: night.date)
        HStack(spacing: 0) {
            info(name)
            if !marked {
                Button(action: onRemove) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundColor(PermStyle.text2)
                        .frame(width: 28, height: 28).background(Circle().fill(PermStyle.fill))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PermPress(scale: 0.92))
                .accessibilityLabel(FirstRunCopy.removeLabel(name))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(PermStyle.card))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(PermStyle.glassline))
        // The later ones share the last delay: with every night showing, one far down is marked in time.
        .animation(reduceMotion ? .easeOut(duration: 0.2)
                   : .spring(duration: 0.38, bounce: 0.4).delay(Double(min(index, 4)) * 0.11), value: marked)
        .task {
            guard photo == nil else { return }
            if let id = night.stops.lazy.flatMap(\.photoIds).first { photo = await images.thumbnail(id) }
        }
    }

    private func info(_ name: FoundNightName) -> some View {
        HStack(spacing: 12) {
            Group {
                if let photo { Image(uiImage: photo).resizable().scaledToFill() } else { IntroNightLights(index: index) }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(name.title).font(Facelift.Fonts.card(16.5, relativeTo: .headline)).foregroundColor(PermStyle.text)
                Text(detail(name)).font(Facelift.Fonts.mono(11.5, relativeTo: .caption)).foregroundColor(PermStyle.text2)
            }
            Spacer(minLength: 0)
            if marked {
                Text(FirstRunCopy.needsATake).font(.system(.caption2, weight: .bold)).foregroundColor(PermStyle.ink)
                    .padding(.horizontal, 9).padding(.vertical, 5).background(Capsule().fill(PermStyle.gradient))
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 1.6).combined(with: .opacity))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// "14 nights to rank · Rank a few", on your profile until they're ranked or put away.
struct FoundNightsRow: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(FirstRunCopy.waitingTitle(count)).font(.system(.subheadline, weight: .semibold))
                    .foregroundColor(PermStyle.text)
                Text(FirstRunCopy.waitingDetail).font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                    .foregroundColor(PermStyle.text2)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            PermPill(title: FirstRunCopy.waitingAction, action: action)
        }
        .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(PermStyle.card))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(PermStyle.glassline))
    }
}

/// On your own profile while it has no photo or no last name (`ProfileMissing`).
struct ProfileDetailsRow: View {
    let missing: ProfileMissing
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(missing.title).font(.system(.subheadline, weight: .semibold)).foregroundColor(PermStyle.text)
                Text(ProfileMissing.detail).font(Facelift.Fonts.mono(11.5, relativeTo: .caption))
                    .foregroundColor(PermStyle.text2)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            PermPill(title: ProfileMissing.action, action: action)
        }
        .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(PermStyle.card))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(PermStyle.glassline))
    }
}

/// At the bottom of your own profile after "Start fresh": the nights that were found, or the look
/// that wasn't taken. Opens the found page again. Its x puts it away for good.
struct PastNightsRow: View {
    let logged: Set<String>
    var store = FoundNightsStore()
    /// The nights changed: the profile's "nights to rank" row is counted again.
    var onChange: () -> Void = {}
    @State private var isOpen = false
    /// Read again from the phone after a change.
    @State private var revision = 0

    var body: some View {
        let _ = revision
        let offer = store.offer(logged: logged)
        // The sheet hangs on the stack, which stays when adding the nights takes the row away.
        VStack(spacing: 0) {
            if let words = FirstRunCopy.pastNightsRow(offer) {
                PastNightsCard(title: words.title, detail: words.detail, action: words.action,
                               onOpen: { isOpen = true }) {
                    store.change { $0.putAway() }
                    changed()
                }
            }
        }
        .sheet(isPresented: $isOpen, onDismiss: changed) {
            FirstRunNightsView(model: sheetModel(offer), onBack: {}, onDone: { isOpen = false })
        }
    }

    private func changed() {
        revision += 1
        onChange()
    }

    private func sheetModel(_ offer: PastNightsOffer) -> FirstRunNightsModel {
        let m = FirstRunNightsModel(store: store, offer: offer)
        let logged = logged
        m.loggedDates = { logged }
        m.venues = { await NightVenueLookup.ask($0) }
        return m
    }
}

private struct PastNightsCard: View {
    let title: String
    let detail: String
    let action: String
    let onOpen: () -> Void
    let onPutAway: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(.subheadline, weight: .semibold)).foregroundColor(PermStyle.text)
                Text(detail).font(Facelift.Fonts.mono(11.5, relativeTo: .caption)).foregroundColor(PermStyle.text2)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                PermPill(title: action, action: onOpen)
                Button(action: onPutAway) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundColor(PermStyle.text2)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PermPress(scale: 0.92))
                .accessibilityLabel(FirstRunCopy.putAwayLabel)
            }
        }
        .padding(.leading, 18).padding(.trailing, 4).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(PermStyle.card))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(PermStyle.glassline))
        .padding(.horizontal, 24).padding(.top, 24)
    }
}

// MARK: - Steps 2 to 6, one after another

struct FirstRunFlowView<Permissions: View>: View {
    let name: String
    let handle: String
    let loggedDates: () -> Set<String>
    /// Steps 4 to 6, given what Back on the first of them does.
    @ViewBuilder let permissions: (_ onBack: @escaping () -> Void) -> Permissions
    @State private var stage = FirstRunStage.saved
    /// Here, not on its page: the setting is read by the time that page is up, and Back finds what was picked.
    /// A name is kept only for an account made on this phone.
    @StateObject private var follow = FirstRunFollowModel(isNewAccount: !FirstRunName.kept.isEmpty)
    /// The account's own name, for someone who logged in on a new phone and so typed none.
    @State private var savedName = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch stage {
            case .style:
                FirstRunStyleView(name: name.isEmpty ? savedName : name, handle: handle) { go(.nights) }
            case .nights:
                FirstRunNightsView(model: nightsModel(), onBack: { go(.style) }, onDone: { go(.follow) })
            case .follow:
                FirstRunFollowView(model: follow, onBack: { go(.nights) }, onDone: { go(.permissions) })
            case .permissions:
                permissions { go(.follow) }
            }
        }
        .transition(.opacity)
        .interactiveDismissDisabled()
        .task { await follow.page.load() }
        .task {
            guard name.isEmpty, let row = try? await SupabaseAPI.shared.fetchMyProfile() else { return }
            savedName = row.displayName ?? ""
        }
    }

    private func nightsModel() -> FirstRunNightsModel {
        let m = FirstRunNightsModel()
        m.loggedDates = loggedDates
        m.venues = { await NightVenueLookup.ask($0) }
        return m
    }

    private func go(_ next: FirstRunStage) {
        next.save()
        Task {
            await FirstRunName.send()
            await FollowRuleSaver.shared.retry()
            await OwnPhoto.shared.send()
        }
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeInOut(duration: 0.35)) { stage = next }
    }
}

#if DEBUG
/// `first-run-name`: a name typed, no photo. `-photo`: one picked. `-dark` for dark. No network.
struct FirstRunNameShot: View {
    static let bases = ["first-run-name", "first-run-name-photo"]
    static let screens = bases + bases.map { $0 + "-dark" }

    let name: String
    @State private var typed = "Maya"
    @StateObject private var model = FirstRunHandleModel(pause: 0) { _ in true }
    @StateObject private var photo: SignUpPhoto

    init(name: String) {
        self.name = name
        let file = name.contains("-photo") ? ProfileShots.avatars["riley"].flatMap(URL.init(string:)) : nil
        _photo = StateObject(wrappedValue: SignUpPhoto(image: file.flatMap { try? Data(contentsOf: $0) }.flatMap(UIImage.init)))
    }

    var body: some View {
        FirstRunNameView(name: $typed, model: model, photo: photo,
                         account: !LaunchFlags.simpleSignUp ? nil : FirstRunAccount(
                            appleButton: AnyView(SignInWithAppleButton(.continue, onRequest: { _ in }, onCompletion: { _ in })
                                .signInWithAppleButtonStyle(name.hasSuffix("-dark") ? .white : .black)
                                .frame(height: 58).clipShape(Capsule())),
                            isBusy: false, problem: nil, onEmail: {}),
                         onContinue: {}, onLogIn: {})
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
            .onAppear { model.nameChanged(typed) }
    }
}
#endif
