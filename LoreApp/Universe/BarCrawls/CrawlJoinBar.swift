import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the one button on a crawl's page, and the line
// under it. Every word is LoreCore's `CrawlJoinContent`, which decides by state:
//
//   not on it     "I'm in", or "Ask to join" on a crawl the host answers
//   full          "Join the waitlist" and "If a spot opens, you're in."
//   going         "You're in", with "Can't make it"
//   waiting       "You're on the waitlist", or "You're next"
//   asked         "Asked to join" (and the same for someone the host said no to: a no is silent)
//
// Over it, once, the room as a fact about the night ("Room for 12"). Never how many are left, and
// your place in line is words (G1). Under it, before the first tap, who'll see (G5).
//
// It draws on the crawl page's night ground, in light mode too.

struct CrawlJoinBar: View {
    let content: CrawlJoinContent
    /// The store is being asked: the bar waits.
    var working = false
    /// Why the last tap didn't take. The page's own words are behind it.
    var problem: String?
    let onTap: () -> Void
    let onLeave: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            if let room = content.room {
                Text(room).font(WeekType.mono(14)).foregroundColor(WeekDark.kicker)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, content.button == nil && content.answer == nil && content.quiet == nil ? 0 : 12)
                    .accessibilityIdentifier("crawl.join.room")
            }
            if let quiet = content.quiet {
                small(quiet).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                answer
                    .disabled(working).opacity(working ? 0.7 : 1)
            }
            if let problem {
                Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(.white)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity).padding(.top, 10)
            }
        }
    }

    @ViewBuilder private var answer: some View {
        if let standing = content.answer {
            HStack(spacing: 8) {
                // The sparkle is for being in. Waiting and asking are said plainly.
                if content.leave != nil, content.line == nil {
                    Image(systemName: "sparkle").accessibilityHidden(true)
                }
                Text(standing).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .scaledFont(size: 16, weight: .bold).foregroundColor(.white)
            .padding(.horizontal, 18).padding(.vertical, typeSize.isAccessibilitySize ? 12 : 0)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(RoundedRectangle(cornerRadius: 27, style: .continuous).fill(Color.white.opacity(0.12)))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("crawl.join.standing")
        } else if let button = content.button {
            WeekCTA(title: button, action: onTap).accessibilityIdentifier("crawl.join")
        }
        if let line = content.line {
            Text(line).scaledFont(size: 15).foregroundColor(WeekDark.body)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity).padding(.top, 10)
        }
        if let leave = content.leave {
            Button(action: onLeave) {
                Text(leave).scaledFont(size: 15.5).foregroundColor(WeekDark.body)
                    .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(WeekPressStyle(scale: 0.98))
            .accessibilityIdentifier("crawl.join.leave")
        }
        if let whoSees = content.whoSees {
            small(whoSees).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 12)
        }
    }

    private func small(_ text: String) -> some View {
        Text(text).scaledFont(size: 13.5).foregroundColor(WeekDark.kicker)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The host's own row where the join bar would be: the way into who's coming, and the room.
/// `CrawlHostJoinContent`'s words. "Someone's asked to join." when someone's waiting on them, with no number.
struct CrawlHostJoinRow: View {
    let content: CrawlHostJoinContent
    var working = false
    var problem: String?
    let onRoster: () -> Void
    let onRoom: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let asked = content.asked {
                Text(asked).scaledFont(size: 15, weight: .semibold).foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 10)
            }
            WeekType.row(typeSize, spacing: 10) {
                if let roster = content.roster {
                    WeekPill(title: roster, fill: Color.white.opacity(0.14), ink: .white, height: 48, horizontal: 18, action: onRoster)
                        .accessibilityIdentifier("crawl.roster.open")
                }
                if let room = content.room {
                    if content.canSetRoom {
                        WeekPill(title: room, fill: Color.white.opacity(0.14), ink: .white, height: 48, horizontal: 18, action: onRoom)
                            .accessibilityHint(CrawlRSVPCopy.roomHint)
                            .accessibilityIdentifier("crawl.room.open")
                    } else {
                        Text(room).font(WeekType.mono(14)).foregroundColor(WeekDark.kicker)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .disabled(working).opacity(working ? 0.7 : 1)
            if let problem {
                Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
