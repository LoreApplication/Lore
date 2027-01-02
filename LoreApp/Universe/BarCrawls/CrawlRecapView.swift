import SwiftUI
import PhotosUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the morning after, on the crawl's page. "How was
// the crawl?" if you haven't said; then everyone's take, the crawl's favorite, the roll, and
// "Share the recap".
//
// Every word is LoreCore's `CrawlRecapContent`, made from what this viewer may see: someone else's
// Fine or Meh never reaches this file, a bar's crawl shows only friends, and nothing counts people.
// It draws on the crawl page's night ground.

struct CrawlRecapView: View {
    /// A screenshot can draw one part on its own.
    enum Part: CaseIterable { case takes, roll, share }

    let content: CrawlRecapContent
    let files: CrawlPhotoFiles
    /// The store is being asked: the buttons wait.
    var working = false
    /// Why the last tap didn't take.
    var problem: String?
    var parts: Set<Part> = Set(Part.allCases)
    /// The take's choices start showing though they've said (a screenshot's).
    var takeOpen = false
    let onGive: (ClipGut, String?) -> Void
    let onAdd: ([PhotosPickerItem]) -> Void
    let onOpenPhoto: (String) -> Void
    let onShare: () -> Void

    /// They tapped "Change", or have just said how it was and may pick a favorite.
    @State private var changing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(content: CrawlRecapContent, files: CrawlPhotoFiles, working: Bool = false, problem: String? = nil,
         parts: Set<Part> = Set(Part.allCases), takeOpen: Bool = false,
         onGive: @escaping (ClipGut, String?) -> Void, onAdd: @escaping ([PhotosPickerItem]) -> Void,
         onOpenPhoto: @escaping (String) -> Void, onShare: @escaping () -> Void) {
        self.content = content
        self.files = files
        self.working = working
        self.problem = problem
        self.parts = parts
        self.takeOpen = takeOpen
        self.onGive = onGive
        self.onAdd = onAdd
        self.onOpenPhoto = onOpenPhoto
        self.onShare = onShare
        _changing = State(initialValue: takeOpen)
    }

    private var asks: Bool { content.ask != nil || changing }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(CrawlRecapCopy.kicker).font(WeekType.mono(12.5)).foregroundColor(WeekDark.kicker)
                .accessibilityAddTraits(.isHeader)
            if parts.contains(.takes) { takes.padding(.top, 10) }
            if parts.contains(.roll) {
                CrawlPhotoRollView(content: content, files: files, working: working, onAdd: onAdd, onOpen: onOpenPhoto)
                    .padding(.top, parts.contains(.takes) ? 28 : 10)
            }
            if parts.contains(.share) {
                WeekCTA(title: content.share, systemImage: "square.and.arrow.up", action: onShare)
                    .disabled(working).opacity(working ? 0.7 : 1)
                    .accessibilityIdentifier("crawl.recap.share")
                    .padding(.top, 24)
            }
            if let problem {
                Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Everyone's take

    @ViewBuilder private var takes: some View {
        VStack(alignment: .leading, spacing: 0) {
            if asks {
                CrawlTakeAsk(content: content, working: working, onGive: { gut, favorite in
                    // Once they've said how it was, the bars stay up to pick a favorite from.
                    changing = true
                    onGive(gut, favorite)
                }, onDone: content.mine == nil ? nil : { set(changing: false) })
            }
            if !asks || !content.sides.isEmpty {
                Text(CrawlRecapCopy.takesKicker).font(WeekType.mono(12.5)).foregroundColor(WeekDark.kicker)
                    .padding(.top, asks ? 24 : 4).padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            if !asks, let mine = content.mine, let me = content.me {
                CrawlTakeRow(person: me, text: mine, onChange: { set(changing: true) })
            }
            ForEach(content.sides) { side in
                CrawlTakeRow(person: side.person, text: side.text)
            }
            if let favorite = content.favorite {
                VStack(alignment: .leading, spacing: 4) {
                    Text(CrawlRecapCopy.crawlFavoriteKicker).font(WeekType.mono(12.5)).foregroundColor(WeekDark.kicker)
                    Text(favorite).font(WeekType.serif(26, .title2)).tracking(-0.3).foregroundColor(WeekDark.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 20)
                .accessibilityElement(children: .combine)
            }
            if let line = content.logLine {
                Text(line).scaledFont(size: 14).foregroundColor(WeekDark.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 18)
            }
        }
    }

    private func set(changing next: Bool) {
        FaceliftHaptics.play(.open)
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.crossfade, reduceMotion: reduceMotion)) { changing = next }
    }
}
