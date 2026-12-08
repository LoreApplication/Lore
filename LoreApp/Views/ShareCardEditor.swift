import SwiftUI

/// Preview + customize + export the share card for a night.
struct ShareCardEditor: View {
    let nightId: String?           // nil for a feed post we don't own (share only)
    let data: ShareCardData
    @Binding var isPresented: Bool

    @State private var layout: CardLayout = .scatter
    @State private var theme: CardTheme = .light
    @State private var images: [String: UIImage] = [:]
    @State private var loadingPhotos = true
    @State private var rendered: UIImage? = nil
    @State private var showShare = false
    @State private var saving = false
    @State private var status: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // Live preview
                    ShareCardView(data: data, layout: layout, theme: theme, images: images)
                        .scaleEffect(0.82)
                        .frame(width: 360 * 0.82, height: 640 * 0.82)
                        .overlay {
                            if loadingPhotos && !data.photoURLs.isEmpty {
                                ProgressView().tint(theme.accent)
                            }
                        }
                        .padding(.top, 8)

                    // Layout picker
                    VStack(alignment: .leading, spacing: 8) {
                        FieldLabel(label: "Layout")
                        HStack(spacing: 8) {
                            ForEach(CardLayout.allCases) { l in
                                chip(l.rawValue, on: layout == l) { layout = l }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)

                    // Theme picker
                    VStack(alignment: .leading, spacing: 8) {
                        FieldLabel(label: "Theme")
                        HStack(spacing: 8) {
                            ForEach(CardTheme.allCases) { t in
                                chip(t.rawValue, on: theme == t) { theme = t }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)

                    if let status = status {
                        Text(status).font(.system(size: 12.5)).foregroundColor(Theme.muted)
                    }

                    VStack(spacing: 10) {
                        PrimaryButton(title: saving ? "Saving…" : "Share", disabled: saving) {
                            exportAndShare()
                        }
                        if nightId != nil {
                            Button(action: { saveToNight() }) {
                                Text(saving ? "Saving…" : "Save to this night")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundColor(Theme.rose)
                            }
                        }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 24)
                }
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Share card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.muted)
                }
            }
            .task { await loadPhotos() }
            .sheet(isPresented: $showShare) {
                if let img = rendered { ShareSheet(items: [img]) }
            }
        }
    }

    private func chip(_ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(on ? .white : Theme.ink)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(on ? Theme.rose : Color.white)
                .overlay(Capsule().stroke(on ? Theme.rose : Theme.line, lineWidth: 1))
                .clipShape(Capsule())
        }
    }

    // MARK: Photos

    private func loadPhotos() async {
        guard !data.photoURLs.isEmpty else { loadingPhotos = false; return }
        var out: [String: UIImage] = [:]
        await withTaskGroup(of: (String, UIImage?).self) { group in
            for url in data.photoURLs {
                group.addTask {
                    guard let u = URL(string: url),
                          let (d, _) = try? await URLSession.shared.data(from: u),
                          let img = UIImage(data: d) else { return (url, nil) }
                    return (url, img)
                }
            }
            for await (url, img) in group { if let img = img { out[url] = img } }
        }
        images = out
        loadingPhotos = false
    }

    // MARK: Render

    @MainActor
    private func renderCard() -> UIImage? {
        let view = ShareCardView(data: data, layout: layout, theme: theme, images: images)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3   // ~1080x1920
        return renderer.uiImage
    }

    private func exportAndShare() {
        if let img = renderCard() {
            rendered = img
            showShare = true
        } else {
            ErrorReporter.shared.report(message: "Share card render returned no image", source: "share_card.render")
            status = "Couldn't build the card. Try again."
        }
    }

    private func saveToNight() {
        guard let nightId = nightId, let img = renderCard(),
              let jpeg = img.jpegData(compressionQuality: 0.9) else { return }
        saving = true; status = nil
        Task {
            do {
                _ = try await SupabaseAPI.shared.saveNightCard(jpeg, nightId: nightId)
                status = "Saved to your night."
            } catch {
                status = error.localizedDescription
            }
            saving = false
        }
    }
}
