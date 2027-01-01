import SwiftUI
import PhotosUI
import LoreCore

struct EditProfileView: View {
    @ObservedObject var profile: ProfileModel
    @ObservedObject var auth: AuthModel
    @Binding var isPresented: Bool

    @State private var photoItem: PhotosPickerItem? = nil
    @State private var uploading = false
    @State private var saving = false
    @State private var error: String?
    @State private var began = false
    /// This sheet's own photo upload, stopped if the sheet closes first.
    @State private var ownUpload: Task<Void, Never>? = nil
    /// Name font (Make it yours): kept on this phone, saved as soon as one is picked.
    @AppStorage(NameFontPicker.storageKey) private var nameFontRaw = NameFontChoice.standard.rawValue
    @State private var showNameFont = false
    @StateObject private var phone = MyPhoneModel()
    @StateObject private var username = MyUsernameModel()
    @State private var asksToRemovePhoto = false

    private var status: EditProfileStatus {
        EditProfileStatus(savingProfile: saving, uploadingHere: uploading,
                          photoChangeInFlight: profile.isChangingAvatar)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Avatar
                    HStack {
                        Spacer()
                        VStack(spacing: 10) {
                            ZStack(alignment: .bottomTrailing) {
                                // A photo picked from the photo viewer that is still saving shows
                                // here, with the spinner, until it's done; Save waits for it.
                                if let pending = profile.photoOnPhone {
                                    Image(uiImage: pending).resizable().scaledToFill()
                                        .frame(width: 92, height: 92)
                                        .clipShape(Circle())
                                } else {
                                    AvatarView(url: profile.avatarUrl,
                                               initial: String(auth.currentUsername.prefix(1)).uppercased(),
                                               size: 92,
                                               bg: personFaceColor(SupabaseAPI.shared.userId ?? ""))
                                }
                                if status.showsSpinner {
                                    ProgressView()
                                        .frame(width: 92, height: 92)
                                        .background(Theme.scrim)
                                        .clipShape(Circle())
                                }
                                PhotosPicker(selection: $photoItem, matching: .images) {
                                    Image(systemName: "camera.fill")
                                        .font(Theme.caption)
                                        .foregroundColor(Theme.onAccent)
                                        .frame(width: 30, height: 30)
                                        .background(Theme.accent)
                                        .clipShape(Circle())
                                        .overlay(Circle().stroke(Theme.background, lineWidth: 2))
                                        // The badge stays in the photo's corner; the tap area grows inward.
                                        .minTapTarget(alignment: .bottomTrailing)
                                }
                                .accessibilityLabel(status.cameraLabel)
                                .disabled(status.pickerDisabled)
                            }
                            Text(status.photoLine)
                                .font(Theme.body).fontWeight(.semibold)
                                .foregroundColor(profile.isChangingAvatar ? Theme.textSecondary : Theme.accent)
                                .multilineTextAlignment(.center)
                                // The camera button already says it.
                                .accessibilityHidden(true)
                            if avatarHasPhoto(profile.avatarUrl) || profile.photoOnPhone != nil, !status.pickerDisabled {
                                TextLinkButton(title: EditProfileStatus.removePhoto) { asksToRemovePhoto = true }
                                    .accessibilityIdentifier("editProfile.removePhoto")
                            }
                        }
                        Spacer()
                    }
                    .padding(.top, Theme.spaceSM)

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Display name")
                        AppTextField(placeholder: "Your name", text: $profile.displayName)
                    }
                    .disabled(status.fieldsDisabled)

                    nameFontRow

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Header color")
                        ProfileAccentPicker()
                    }
                        .disabled(status.fieldsDisabled)

                    UsernameField(model: username, shown: auth.currentUsername)
                        .disabled(status.fieldsDisabled)

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Bio")
                        TextField("A line about your taste…", text: $profile.bio, axis: .vertical)
                            .font(Theme.body)
                            .lineLimit(2...4)
                            .padding(Theme.spaceMD)
                            .background(Theme.surface).cornerRadius(Theme.radiusMD)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.fieldBorder, lineWidth: 1))
                    }
                    .disabled(status.fieldsDisabled)

                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        FieldLabel(label: "Taste tags")
                        Text("What do you love? Tap to add.")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        WrapHStack(spacing: 7) {
                            ForEach(TASTE_TAG_OPTIONS, id: \.self) { tag in
                                let on = profile.tasteTags.contains(tag)
                                Button(action: {
                                    FaceliftHaptics.selection()
                                    if on { profile.tasteTags.removeAll { $0 == tag } }
                                    else { profile.tasteTags.append(tag) }
                                }) {
                                    Text(tag)
                                        .font(Theme.caption)
                                        .foregroundColor(on ? Theme.onAccent : Theme.text)
                                        .padding(.horizontal, Theme.spaceMD).padding(.vertical, 7)
                                        .background(on ? Theme.accent : Theme.surface)
                                        .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
                                        .clipShape(Capsule())
                                        .minTapTarget()
                                }
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                    .disabled(status.fieldsDisabled)

                    // Not there until the server has the function for it. Last, so nothing above it
                    // moves when it comes in.
                    if phone.isOffered {
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(label: MyPhone.label)
                            AppTextField(placeholder: MyPhone.placeholder, text: $phone.text, singleLine: true,
                                         label: MyPhone.label, input: .phone)
                                .accessibilityIdentifier("editProfile.phone")
                            Text(MyPhone.note)
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .disabled(status.fieldsDisabled)
                    }

                    if let error = error {
                        Text(error).font(Theme.caption).foregroundColor(Theme.accent)
                    }

                    PrimaryButton(title: status.saveTitle, disabled: status.saveDisabled) {
                        // Set before the task starts, so a second tap can't start another save.
                        guard !saving else { return }
                        FaceliftHaptics.answer()
                        saving = true
                        Task {
                            // The number first: a refused one leaves the rest unsaved, so Cancel
                            // still puts it all back.
                            // What's plainly wrong with the username stops all of it: a change counts
                            // toward a limit, so it isn't sent until the number is in.
                            if let problem = username.problem {
                                error = problem
                            } else if let problem = await phone.save() {
                                error = problem
                            } else if let problem = await username.save() {
                                error = problem
                            } else {
                                error = await profile.save()
                            }
                            saving = false
                            if error == nil {
                                profile.endEditing()
                                isPresented = false
                            }
                        }
                    }
                    .padding(.top, Theme.spaceXS)
                }
                .padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        profile.cancelEditing()
                        isPresented = false
                    }
                    .foregroundColor(Theme.textSecondary)
                    // Not while Save is going (it may be waiting for a photo upload).
                    .disabled(!status.canCancel)
                }
            }
            // Nor a swipe down.
            .interactiveDismissDisabled(!status.canCancel)
            // Once per sheet (not again when the photo picker closes), so Cancel and a swipe
            // down (the presenter's onDismiss) go back to what it opened with.
            .onAppear {
                guard !began else { return }
                began = true
                profile.beginEditing()
            }
            // A photo from the photo viewer still saving: VoiceOver hears it when the sheet opens
            // with one, or when one starts.
            .task(id: profile.isChangingAvatar) {
                guard let line = status.announcement else { return }
                UIAccessibility.post(notification: .announcement, argument: line)
            }
            // That photo didn't save: say so here, where the person is.
            .onChange(of: profile.avatarChangeError) { _, message in
                guard let message else { return }
                error = message
                UIAccessibility.post(notification: .announcement, argument: message)
            }
            .onDisappear { ownUpload?.cancel() }
            .sheet(isPresented: $showNameFont) {
                NameFontPicker(name: previewName, isPresented: $showNameFont)
            }
            // Profile's own load may have failed (offline). Try again here before anything is saved.
            .task { await profile.load() }
            .task { await phone.load() }
            .task { await username.load() }
            .question(EditProfileStatus.removePhotoQuestion, message: EditProfileStatus.removePhotoMessage,
                      action: EditProfileStatus.removePhoto, isPresented: $asksToRemovePhoto) { profile.removeAvatar() }
            .onChange(of: photoItem) { _, item in
                guard let item = item else { return }
                // So picking the same photo again (after one that failed) counts as a pick.
                photoItem = nil
                ownUpload = Task {
                    uploading = true; error = nil
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        error = await profile.uploadAvatar(img)
                    } else {
                        error = "Couldn't load that image."
                    }
                    uploading = false
                }
            }
        }
        .failureHaptic(error)
    }
}

extension EditProfileView {
    /// Your name as typed, for the name font's preview.
    private var previewName: String {
        NameFontCopy.previewName(displayName: profile.displayName, username: auth.currentUsername)
    }

    /// "Name font": your name in the font you picked; opens the six choices.
    private var nameFontRow: some View {
        NameFontRow(choice: NameFontChoice.decode(nameFontRaw), name: previewName) {
            showNameFont = true
        }
    }
}

#if DEBUG
extension EditProfileView {
    /// ScreenshotHarness only (`account-username…`): with a username model that asks nobody.
    init(profile: ProfileModel, auth: AuthModel, isPresented: Binding<Bool>, username: MyUsernameModel) {
        self.profile = profile
        self.auth = auth
        _isPresented = isPresented
        _username = StateObject(wrappedValue: username)
    }
}
#endif

// MARK: - Username

/// Your username in Edit profile, checked as it's typed. `field` stays nil until the server can change
/// it: then the page shows it as it always has, with nothing to tap.
@MainActor
final class MyUsernameModel: ObservableObject {
    @Published private(set) var status: UsernameChange.Status?
    @Published private(set) var field: FirstRunHandleModel?
    private let pause: UInt64
    private let fetch: () async throws -> UsernameChange.Status?
    private let isFree: (String) async -> Bool?
    private let change: (String) async throws -> Void

    init(pause: UInt64 = 380_000_000,
         fetch: @escaping () async throws -> UsernameChange.Status? = { try await SupabaseAPI.shared.fetchMyUsername() },
         isFree: @escaping (String) async -> Bool? = { await SupabaseAPI.shared.usernameIsFree($0, asMe: true) },
         change: @escaping (String) async throws -> Void = { try await SupabaseAPI.shared.changeUsername(to: $0) }) {
        self.pause = pause
        self.fetch = fetch
        self.isFree = isFree
        self.change = change
    }

    func load() async {
        guard field == nil, let answer = try? await fetch() else { return }
        field = FirstRunHandleModel(handle: answer.username, pause: pause, suggests: false, isFree: isFree)
        status = answer
    }

    /// What's wrong with what's typed, before anything is saved.
    var problem: String? {
        guard let status, let field else { return nil }
        return UsernameChange.problem(status, typed: field.handle, state: field.state)
    }

    /// Nil when it's saved, or there was nothing to change. Otherwise the line to show.
    func save() async -> String? {
        guard let status, let field, !UsernameChange.isUnchanged(status, typed: field.handle) else { return nil }
        if let problem { return problem }
        let name = field.handle
        do {
            try await change(name)
            // The rest of the page may still fail to save: this part is done.
            self.status = UsernameChange.Status(username: name, changesLeft: max(0, status.changesLeft - 1))
            return nil
        } catch {
            // Someone took it since, or the last change was on another phone: the line under it agrees.
            field.recheck()
            return plainMessage(error, fallback: UsernameChange.failed)
        }
    }
}

struct UsernameField: View {
    @ObservedObject var model: MyUsernameModel
    /// The username the phone has, for when there's no change to offer.
    let shown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(label: "Username")
            if let status = model.status, let field = model.field {
                UsernameEntry(status: status, field: field)
            } else {
                ReadOnlyUsername(name: shown)
            }
        }
    }
}

private struct ReadOnlyUsername: View {
    let name: String

    var body: some View {
        WrappingText("@\(name)")
            .font(Theme.body).foregroundColor(Theme.textSecondary)
            .padding(Theme.spaceMD).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.border.opacity(0.4)).cornerRadius(Theme.radiusMD)
    }
}

private struct UsernameEntry: View {
    let status: UsernameChange.Status
    @ObservedObject var field: FirstRunHandleModel

    private var note: String { UsernameChange.note(status, typed: field.handle, state: field.state) }
    private var isWrong: Bool {
        guard !UsernameChange.isUnchanged(status, typed: field.handle), field.state != .checking else { return false }
        return UsernameChange.problem(status, typed: field.handle, state: field.state) != nil
    }

    var body: some View {
        if status.changesLeft > 0 {
            AppTextField(placeholder: "yourname", text: Binding(get: { field.handle }, set: { field.typed($0) }),
                         singleLine: true, label: "Username", input: LoginView.usernameInput)
                .accessibilityIdentifier("editProfile.username")
                .accessibilityHint(UsernameChange.note(status, typed: status.username, state: .empty))
        } else {
            ReadOnlyUsername(name: status.username)
        }
        Text(note)
            .font(Theme.caption)
            .foregroundColor(isWrong ? Theme.accent : Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("editProfile.usernameNote")
            // Free or taken, heard without leaving the field.
            .onChange(of: field.state) { _, state in
                guard !UsernameChange.isUnchanged(status, typed: field.handle) else { return }
                switch state {
                case .free, .taken: UIAccessibility.post(notification: .announcement, argument: note)
                default: break
                }
            }
    }
}

// MARK: - Phone

/// Your phone number in Edit profile. `isOffered` stays false until the server can change it.
@MainActor
final class MyPhoneModel: ObservableObject {
    @Published var text = ""
    @Published private(set) var isOffered = false
    private var stored: String?

    func load() async {
        guard !isOffered, let answer = try? await SupabaseAPI.shared.fetchMyPhone() else { return }
        stored = answer.number
        text = MyPhone.shown(stored)
        isOffered = true
    }

    /// Nil when it's saved, or there was nothing to change. Otherwise the line to show.
    func save() async -> String? {
        guard isOffered else { return nil }
        let number: String?
        switch MyPhone.change(stored: stored, typed: text) {
        case .none: return nil
        case .problem(let line): return line
        case .remove: number = nil
        case .set(let new): number = new
        }
        do {
            try await SupabaseAPI.shared.setMyPhone(number)
            stored = number
            text = MyPhone.shown(number)
            return nil
        } catch {
            return plainMessage(error, fallback: MyPhone.failed)
        }
    }
}

// MARK: - Name font (Make it yours)

/// The row in Edit profile: your name in your name font, its label, and a chevron.
struct NameFontRow: View {
    let choice: NameFontChoice
    let name: String
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(label: NameFontCopy.title)
            Button(action: action) { rowContent }
                .buttonStyle(.plain)
                .accessibilityLabel("\(NameFontCopy.title), \(choice.label)")
                .accessibilityHint("Shows the name fonts.")
        }
    }

    private var rowContent: some View {
        HStack(spacing: Theme.spaceMD) {
            Text(name)
                .font(Facelift.Fonts.name(choice, size: 24, relativeTo: .title3))
                .foregroundColor(Theme.text)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.6)
                .padding(.trailing, choice.isItalic ? 4 : 0)
            Spacer(minLength: Theme.spaceSM)
            Text(choice.label)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize()
            Image(systemName: "chevron.right")
                .font(Theme.caption).fontWeight(.semibold)
                .foregroundColor(Theme.textSecondary)
        }
        .padding(Theme.spaceMD)
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusMD)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
        .contentShape(Rectangle())
    }
}

/// Make it yours: the six name fonts, each showing your own name. A tap picks one, and it's kept
/// on this phone for this account at once (no server change). Your profile header uses it.
struct NameFontPicker: View {
    /// The `@AppStorage` key for the signed-in account (`NameFontStore.key`). The profile header
    /// and Edit profile read the same key, so a pick shows everywhere at once.
    static var storageKey: String {
        NameFontStore.key(userId: SupabaseAPI.shared.userId) ?? "lore.nameFont.signedOut"
    }

    let name: String
    @Binding var isPresented: Bool
    @AppStorage(NameFontPicker.storageKey) private var raw = NameFontChoice.standard.rawValue

    private var current: NameFontChoice { NameFontChoice.decode(raw) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    Text(NameFontCopy.subtitle)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(NameFontChoice.allCases) { choice in
                        NameFontOption(choice: choice, name: name, selected: choice == current) {
                            raw = choice.rawValue
                        }
                    }
                }
                .padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(NameFontCopy.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }
                        .foregroundColor(Theme.accent)
                }
            }
        }
    }
}

/// One name font: its label over your name drawn in it, ringed in the accent when it's yours.
struct NameFontOption: View {
    let choice: NameFontChoice
    let name: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) { content }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(choice.label)
            .accessibilityValue(name)
            .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            HStack(spacing: Theme.spaceSM) {
                Text(choice.label)
                    .font(Theme.caption).fontWeight(.semibold)
                    .foregroundColor(selected ? Theme.accent : Theme.textSecondary)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(Theme.caption).fontWeight(.bold)
                        .foregroundColor(Theme.accent)
                }
            }
            Text(name)
                .font(Facelift.Fonts.name(choice, size: 34, relativeTo: .title))
                .foregroundColor(Theme.text)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                .minimumScaleFactor(0.5)
                .fixedSize(horizontal: false, vertical: true)
                // The italics' last letter leans past its advance.
                .padding(.trailing, choice.isItalic ? 6 : 0)
        }
        .padding(Theme.spaceLG)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG)
            .stroke(selected ? Theme.accent : Theme.border, lineWidth: selected ? 2 : 1))
        .contentShape(Rectangle())
    }
}

/// Shared avatar renderer — async image with colored-initial fallback.
struct AvatarView: View {
    let url: String?
    let initial: String
    var size: CGFloat = 56
    /// The facelift's default face: the pastel pink (was the crimson accent).
    var bg: Color = Facelift.Colors.pastelFace(key: "")
    /// The initial's font, when not the display serif.
    var initialFont: Font? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let url = url, let u = URL(string: url) {
                CachedImage(url: u, tile: size) { phase in
                    switch phase {
                    case .success(let img): img.resizable().scaledToFill()
                    case .empty: bg
                    default: fallback
                    }
                }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var fallback: some View {
        ZStack {
            bg
            Text(initial)
                .font(initialFont ?? Theme.display)
                .minimumScaleFactor(0.3)
                .lineLimit(1)
                .padding(size * 0.2)
                // Ink on the pastel faces, light ink on a dark one (4.5:1 either way).
                .foregroundColor(faceInitialInk(on: bg, scheme: colorScheme))
        }
    }

    /// The initial's colour: white or near-black, whichever reads on `bg` in light and in dark mode
    /// (`onAccent` alone was near-black on every mid-tone circle in dark mode).
    static func ink(on bg: Color) -> Color {
        let ground = UIColor(bg)
        return Color(uiColor: UIColor { traits in
            let hex = ColorMath.ink(on: Self.rgbHex(ground.resolvedColor(with: traits)))
            return hex == ColorMath.lightInk
                ? UIColor.white
                : UIColor(red: 0x1A / 255, green: 0x16 / 255, blue: 0x14 / 255, alpha: 1)
        })
    }

    /// 0xRRGGBB of an already resolved colour.
    private static func rgbHex(_ color: UIColor) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }
}

// MARK: - Profile photo viewer

/// A profile's photo, full screen: pinch (or double-tap) to zoom, drag to look around while
/// zoomed, swipe down or the X to close. On your own profile, Change photo and Edit profile sit
/// along the bottom. With Reduce Motion the photo fades rather than shrinking as it's pulled,
/// and nothing springs.
struct AvatarPhotoViewer: View {
    let url: String?
    /// A photo just picked that is still saving: it shows in place of `url`.
    var pending: UIImage? = nil
    let initial: String
    var canEdit: Bool = false
    /// The short line after a change failed and the old photo came back.
    var error: String? = nil
    var onPick: (PhotosPickerItem) -> Void = { _ in }
    var onEditProfile: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The close circle grows with its glyph so the xmark never spills out of it.
    @ScaledMetric(relativeTo: .body) private var closeSize: CGFloat = 36
    @State private var zoom: CGFloat = 1
    @State private var pinchStart: CGFloat? = nil
    @State private var pan: CGSize = .zero
    @State private var panStart: CGSize = .zero
    /// How far the photo has been pulled down toward closing.
    @State private var pull: CGFloat = 0
    @State private var photoItem: PhotosPickerItem? = nil

    private var settle: Animation? { reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85) }

    var body: some View {
        ZStack {
            Color.black
                .opacity(AvatarViewerGesture.backdropOpacity(translationY: Double(pull)))
                .ignoresSafeArea()
            GeometryReader { geo in
                photo
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(zoom * pullScale)
                    .offset(x: pan.width, y: pan.height + (reduceMotion ? 0 : pull))
                    .opacity(reduceMotion ? AvatarViewerGesture.backdropOpacity(translationY: Double(pull)) : 1)
                    .contentShape(Rectangle())
                    .gesture(magnify(size: geo.size).simultaneously(with: drag(size: geo.size)))
                    .onTapGesture(count: 2) { doubleTap() }
                    .accessibilityElement()
                    .accessibilityLabel("Profile photo")
                    .accessibilityAddTraits(.isImage)
            }
            .ignoresSafeArea()
            // The controls keep to the safe area; the empty space between them passes touches
            // through to the photo.
            VStack(spacing: 0) {
                HStack {
                    Spacer(minLength: 0)
                    closeButton
                }
                Spacer(minLength: 0)
                if canEdit { bottomBar }
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .statusBarHidden(pull > 0)
        // VoiceOver's two-finger scrub closes it, as it does a sheet.
        .accessibilityAction(.escape) { dismiss() }
        // It fades as it's pulled: to the profile under it, not to white.
        .modifier(ClearBehind(on: LaunchFlags.swipeDownCloses))
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            // The new photo starts at its fitted size.
            zoom = 1; pan = .zero; panStart = .zero
            onPick(item)
        }
    }

    // MARK: Photo

    @ViewBuilder
    private var photo: some View {
        if let pending {
            Image(uiImage: pending).resizable().scaledToFit()
        } else if let url, avatarHasPhoto(url), let u = URL(string: url) {
            CachedImage(url: u) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit()
                case .failure:
                    Label("Couldn't load this photo", systemImage: "exclamationmark.triangle")
                        .font(Theme.caption)
                        .foregroundStyle(.secondary)
                default:
                    LineLoader()
                }
            }
        } else {
            AvatarView(url: nil, initial: initial, size: 220)
        }
    }

    /// As the photo is pulled down it shrinks a little, to 85% at 300 pt (not with Reduce Motion).
    private var pullScale: CGFloat {
        guard !reduceMotion, pull > 0 else { return 1 }
        return max(0.85, 1 - pull / 2000)
    }

    // MARK: Gestures

    private func magnify(size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = pinchStart ?? zoom
                pinchStart = start
                zoom = CGFloat(AvatarViewerGesture.clampedZoom(Double(start * value.magnification)))
            }
            .onEnded { _ in
                pinchStart = nil
                if AvatarViewerGesture.isFitted(Double(zoom)) {
                    withAnimation(settle) { zoom = 1; pan = .zero; panStart = .zero }
                } else {
                    withAnimation(settle) { pan = clamped(pan, size: size) }
                    panStart = pan
                }
            }
    }

    private func drag(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if AvatarViewerGesture.isFitted(Double(zoom)) {
                    pull = max(0, value.translation.height)
                } else {
                    // A second finger zoomed in mid-pull: the photo isn't being pulled down any more.
                    if pull != 0 { pull = 0 }
                    pan = clamped(CGSize(width: panStart.width + value.translation.width,
                                         height: panStart.height + value.translation.height), size: size)
                }
            }
            .onEnded { value in
                if AvatarViewerGesture.isFitted(Double(zoom)) {
                    if AvatarViewerGesture.shouldDismiss(translationY: Double(value.translation.height),
                                                         predictedEndY: Double(value.predictedEndTranslation.height),
                                                         zoom: Double(zoom)) {
                        dismiss()
                    } else {
                        withAnimation(settle) { pull = 0 }
                    }
                } else {
                    if pull != 0 { withAnimation(settle) { pull = 0 } }
                    panStart = pan
                }
            }
    }

    private func doubleTap() {
        let target = CGFloat(AvatarViewerGesture.doubleTapTarget(from: Double(zoom)))
        withAnimation(settle) {
            zoom = target
            if target == 1 { pan = .zero }
        }
        panStart = target == 1 ? .zero : pan
    }

    private func clamped(_ offset: CGSize, size: CGSize) -> CGSize {
        CGSize(width: AvatarViewerGesture.clampedPan(Double(offset.width), zoom: Double(zoom), length: Double(size.width)),
               height: AvatarViewerGesture.clampedPan(Double(offset.height), zoom: Double(zoom), length: Double(size.height)))
    }

    // MARK: Controls

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(Theme.body.weight(.semibold))
                .frame(width: closeSize, height: closeSize)
                .background(.ultraThinMaterial, in: Circle())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .padding(.horizontal, Theme.spaceMD)
        .padding(.top, Theme.spaceSM)
        .opacity(pull > 0 ? 0 : 1)
    }

    /// Change photo and Edit profile, side by side (stacked at the accessibility sizes), with
    /// the failed-change line above them.
    private var bottomBar: some View {
        VStack(spacing: Theme.spaceSM) {
            if let error {
                Text(error)
                    .font(Theme.caption)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: Theme.radiusSM))
            }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: Theme.spaceSM))
                : AnyLayout(HStackLayout(spacing: Theme.spaceSM))
            layout {
                ForEach(AvatarViewerButton.buttons(canEdit: canEdit), id: \.self) { button in
                    switch button {
                    case .changePhoto:
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            barLabel(button.title, symbol: "camera")
                        }
                        .buttonStyle(.plain)
                    case .editProfile:
                        Button(action: onEditProfile) {
                            barLabel(button.title, symbol: "pencil")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, Theme.spaceLG)
        .padding(.bottom, Theme.spaceSM)
        .opacity(pull > 0 ? 0 : 1)
    }

    private func barLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(Theme.body.weight(.semibold))
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceXS)
            .background(.ultraThinMaterial, in: Capsule())
            .contentShape(Capsule())
    }
}
