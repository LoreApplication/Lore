import SwiftUI
import PhotosUI

/// Reusable "add photos" section: shows selected photos as thumbnails plus a
/// picker button. Binds to an array of UIImages held by the parent.
struct NightPhotosSection: View {
    @Binding var images: [UIImage]
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack {
                FieldLabel(label: "Photos")
                if loading { ProgressView().scaleEffect(0.6).padding(.leading, Theme.spaceXS) }
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.spaceSM) {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 10, matching: .images) {
                        VStack(spacing: Theme.spaceXS) {
                            Image(systemName: "plus").font(.system(size: 18))
                            Text("Add").font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(Theme.accent)
                        .frame(width: 72, height: 72)
                        .background(Theme.accentWash)
                        .cornerRadius(Theme.radiusMD)
                    }

                    ForEach(Array(images.enumerated()), id: \.offset) { i, img in
                        ZStack(alignment: .topTrailing) {
                            Image(uiImage: img)
                                .resizable().scaledToFill()
                                .frame(width: 72, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            Button(action: { images.remove(at: i) }) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundColor(Theme.onScrim)
                                    .background(Circle().fill(Theme.scrim))
                            }
                            .padding(Theme.spaceXS)
                        }
                    }
                }
            }
        }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                loading = true
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        images.append(img)
                    }
                }
                pickerItems = []
                loading = false
            }
        }
    }
}
