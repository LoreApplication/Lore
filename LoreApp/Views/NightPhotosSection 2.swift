import SwiftUI
import PhotosUI

/// Reusable "add photos" section: shows selected photos as thumbnails plus a
/// picker button. Binds to an array of UIImages held by the parent.
struct NightPhotosSection: View {
    @Binding var images: [UIImage]
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                FieldLabel(label: "Photos")
                if loading { ProgressView().scaleEffect(0.6).padding(.leading, 4) }
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 10, matching: .images) {
                        VStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 18))
                            Text("Add").font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(Theme.rose)
                        .frame(width: 72, height: 72)
                        .background(Theme.blush)
                        .cornerRadius(12)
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
                                    .foregroundColor(.white)
                                    .background(Circle().fill(Color.black.opacity(0.4)))
                            }
                            .padding(4)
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
