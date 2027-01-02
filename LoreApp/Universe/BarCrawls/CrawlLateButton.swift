import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): "Running late". Only ever said by the person
// themselves (G4): one tap opens it, one more says which, "Meet you at Employees Only" or "On my
// way". What the others read is what was chosen: "Sam will meet you at Employees Only."
//
// Nobody is marked late by the clock, by the host or by not tapping "I'm here", and it clears
// without a word when they do tap. There's no way here to say it about anyone else.

struct CrawlLateButton: View {
    let late: CrawlLiveContent.Late
    var working = false
    /// Starts with the two choices showing (a screenshot's).
    var startsOpen = false
    let onPick: (CrawlLiveContent.Choice) -> Void

    @State private var isOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(late: CrawlLiveContent.Late, working: Bool = false, startsOpen: Bool = false,
         onPick: @escaping (CrawlLiveContent.Choice) -> Void) {
        self.late = late
        self.working = working
        self.startsOpen = startsOpen
        self.onPick = onPick
        _isOpen = State(initialValue: startsOpen)
    }

    /// Something's been said already: the choices stay showing, with theirs marked.
    private var hasSaid: Bool { late.choices.contains(where: \.isPicked) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                FaceliftHaptics.play(.open)
                withAnimation(Facelift.Motion.resolved(Facelift.Motion.crossfade, reduceMotion: reduceMotion)) { isOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(late.title).scaledFont(size: 15.5, weight: .semibold)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: isOpen || hasSaid ? "chevron.up" : "chevron.down").font(.system(size: 12, weight: .bold))
                        .accessibilityHidden(true)
                }
                .foregroundColor(WeekDark.body)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(WeekPressStyle(scale: 0.98))
            .accessibilityHint(CrawlLiveCopy.lateHint)
            .accessibilityIdentifier("crawl.live.late")
            if isOpen || hasSaid {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(late.choices) { choice in
                        Button {
                            guard !choice.isPicked else { return }
                            onPick(choice)
                        } label: {
                            HStack(spacing: 8) {
                                if choice.isPicked {
                                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).accessibilityHidden(true)
                                }
                                Text(choice.title).scaledFont(size: 15, weight: .semibold)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .frame(minHeight: 48)
                            .background(Color.white.opacity(choice.isPicked ? 0.24 : 0.14),
                                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        }
                        .buttonStyle(WeekPressStyle(scale: 0.97))
                        .accessibilityAddTraits(choice.isPicked ? .isSelected : [])
                        .accessibilityIdentifier("crawl.live.late." + choice.id)
                    }
                }
                .disabled(working).opacity(working ? 0.7 : 1)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
