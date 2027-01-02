import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the host's own controls for the night. "Start the
// crawl", "We're here" at each stop, "Time to move", and "That's the night" at the last stop.
//
// "Time to move" is the host's tap, once per walk (G3). The clock never sends one: when it's about
// time, it only makes this button the bright one and says so to the host
// (`CrawlLiveEngine.suggestsMove`). Once it's been said for a walk it's spent, and the row says
// "You said it's time to move." Nobody else ever sees these.

struct CrawlHostControls: View {
    enum Tap: Equatable {
        case start
        case arrive(Int)
        case move
        case finish
    }

    let host: CrawlLiveContent.Host
    var working = false
    let onTap: (Tap) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(CrawlLiveCopy.hostKicker).font(WeekType.mono(12.5)).foregroundColor(WeekDark.kicker)
            if let line = host.moveLine {
                Text(line).scaledFont(size: 15, weight: .semibold).foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let sent = host.moveSent {
                Text(sent).scaledFont(size: 15).foregroundColor(WeekDark.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Group {
                if let start = host.start {
                    WeekCTA(title: start) { onTap(.start) }.accessibilityIdentifier("crawl.live.start")
                }
                if let move = host.move, host.moveIsLit {
                    // It's about time: the bright one.
                    WeekCTA(title: move, systemImage: "figure.walk") { onTap(.move) }
                        .accessibilityHint(CrawlLiveCopy.moveHint)
                        .accessibilityIdentifier("crawl.live.move")
                }
                if (host.move != nil && !host.moveIsLit) || host.arrive != nil {
                    WeekType.row(typeSize, spacing: 10) {
                        if let move = host.move, !host.moveIsLit {
                            quiet(move) { onTap(.move) }
                                .accessibilityHint(CrawlLiveCopy.moveHint)
                                .accessibilityIdentifier("crawl.live.move")
                        }
                        if let arrive = host.arrive, let index = host.arriveIndex {
                            quiet(arrive) { onTap(.arrive(index)) }.accessibilityIdentifier("crawl.live.arrive")
                        }
                    }
                }
                if let finish = host.finish {
                    WeekCTA(title: finish) { onTap(.finish) }.accessibilityIdentifier("crawl.live.finish")
                }
            }
            .disabled(working).opacity(working ? 0.7 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func quiet(_ title: String, action: @escaping () -> Void) -> some View {
        WeekPill(title: title, fill: Color.white.opacity(0.14), ink: .white, height: 48, horizontal: 18, action: action)
    }
}
