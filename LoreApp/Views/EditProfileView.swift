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
                                        .background(Color.black.opacity(0.3))
                                        .clipShape(Circle())
                                }
                                PhotosPicker(selection: $photoItem, matching: .images) {
                                    Image(systemName: "camera.fill")
                                        .font(.system(size: 13))
                                        .foregroundColor(.white)
                                        .frame(width: 30, height: 30)
                                        .background(Theme.rose)
                                        .clipShape(Circle())
                                        .overlay(Circle().stroke(Theme.paper, lineWidth: 2))
                                }
                            }
                            Text("Change photo").font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(Theme.rose)
                        }
                        Spacer()
                    }
                    .padding(.top, 8)

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Display name")
                        AppTextField(placeholder: "Your name", text: $profile.displayName)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Username")
                        Text("@\(auth.currentUsername)")
                            .font(.system(size: 15)).foregroundColor(Theme.muted)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.line.opacity(0.4)).cornerRadius(12)
                        Text("Username can't be changed.")
                            .font(.system(size: 11)).foregroundColor(Theme.muted)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Bio")
                        TextField("A line about your taste…", text: $profile.bio, axis: .vertical)
                            .font(.system(size: 15))
                            .lineLimit(2...4)
                            .padding(12)
                            .background(Color.white).cornerRadius(12)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        FieldLabel(label: "Taste tags")
                        Text("What do you love? Tap to add.")
                            .font(.system(size: 11.5)).foregroundColor(Theme.muted)
                        WrapHStack(spacing: 7) {
                            ForEach(TASTE_TAG_OPTIONS, id: \.self) { tag in
                                let on = profile.tasteTags.contains(tag)
                                Button(action: {
                                    if on { profile.tasteTags.removeAll { $0 == tag } }
                                    else { profile.tasteTags.append(tag) }
                                }) {
                                    Text(tag)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(on ? .white : Theme.ink)
                                        .padding(.horizontal, 12).padding(.vertical, 7)
                                        .background(on ? Theme.rose : Color.white)
                                        .overlay(Capsule().stroke(on ? Theme.rose : Theme.line, lineWidth: 1))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }

                    if let error = error {
                        Text(error).font(.system(size: 12.5)).foregroundColor(Theme.rose)
                    }

                    PrimaryButton(title: saving ? "Saving…" : "Save profile", disabled: saving || uploading) {
                        Task {
                            saving = true
                            error = await profile.save()
                            saving = false
                            if error == nil { isPresented = false }
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(18)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { isPresented = false }.foregroundColor(Theme.muted)
                }
            }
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
    var bg: Color = Theme.rose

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
                .font(.system(size: size * 0.4, weight: .bold, design: .serif))
                .foregroundColor(.white)
        }
    }
}
