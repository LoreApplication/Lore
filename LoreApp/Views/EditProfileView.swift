import SwiftUI
import PhotosUI

struct EditProfileView: View {
    @ObservedObject var profile: ProfileModel
    @ObservedObject var auth: AuthModel
    @Binding var isPresented: Bool

    @State private var photoItem: PhotosPickerItem? = nil
    @State private var uploading = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Avatar
                    HStack {
                        Spacer()
                        VStack(spacing: 10) {
                            ZStack(alignment: .bottomTrailing) {
                                AvatarView(url: profile.avatarUrl,
                                           initial: String(auth.currentUsername.prefix(1)).uppercased(),
                                           size: 92)
                                if uploading {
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
                                }
                                .accessibilityLabel("Change photo")
                            }
                            Text("Change photo").font(Theme.body).fontWeight(.semibold)
                                .foregroundColor(Theme.accent)
                        }
                        Spacer()
                    }
                    .padding(.top, Theme.spaceSM)

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Display name")
                        AppTextField(placeholder: "Your name", text: $profile.displayName)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Username")
                        Text("@\(auth.currentUsername)")
                            .font(Theme.body).foregroundColor(Theme.textSecondary)
                            .padding(Theme.spaceMD).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.border.opacity(0.4)).cornerRadius(Theme.radiusMD)
                        Text("Username can't be changed.")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Bio")
                        TextField("A line about your taste…", text: $profile.bio, axis: .vertical)
                            .font(Theme.body)
                            .lineLimit(2...4)
                            .padding(Theme.spaceMD)
                            .background(Theme.surface).cornerRadius(Theme.radiusMD)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.fieldBorder, lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        FieldLabel(label: "Taste tags")
                        Text("What do you love? Tap to add.")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        WrapHStack(spacing: 7) {
                            ForEach(TASTE_TAG_OPTIONS, id: \.self) { tag in
                                let on = profile.tasteTags.contains(tag)
                                Button(action: {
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
                                }
                            }
                        }
                    }

                    if let error = error {
                        Text(error).font(Theme.caption).foregroundColor(Theme.accent)
                    }

                    PrimaryButton(title: saving ? "Saving…" : "Save profile", disabled: saving || uploading) {
                        Task {
                            saving = true
                            error = await profile.save()
                            saving = false
                            if error == nil { isPresented = false }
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
                    Button("Cancel") { isPresented = false }.foregroundColor(Theme.textSecondary)
                }
            }
            // Profile's own load may have failed (offline). Try again here before anything is saved.
            .task { await profile.load() }
            .onChange(of: photoItem) { _, item in
                guard let item = item else { return }
                Task {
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
    }
}

/// Shared avatar renderer — async image with colored-initial fallback.
struct AvatarView: View {
    let url: String?
    let initial: String
    var size: CGFloat = 56
    var bg: Color = Theme.accent

    var body: some View {
        Group {
            if let url = url, let u = URL(string: url) {
                AsyncImage(url: u) { phase in
                    switch phase {
                    case .success(let img): img.resizable().scaledToFill()
                    case .empty: ProgressView()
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
                .font(Theme.display)
                .minimumScaleFactor(0.3)
                .lineLimit(1)
                .padding(size * 0.2)
                .foregroundColor(Theme.onAccent)
        }
    }
}
