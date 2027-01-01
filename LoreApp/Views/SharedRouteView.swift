import SwiftUI
import UIKit
import LoreCore

// The shared route (behind `LaunchFlags.overlappingNights`, on): today's route list, with a
// small stack of the faces that were at each stop and, between stops, one grey line of story
// ("You got here · 10:15 PM", "Ben headed home", "Maya joined"). Stops you weren't at are
// indented and grey ("Sam kept going"). No lines, no per-person colours to learn. When everyone
// was together all night there is no story: the faces show once, at the top of the page.
// The story itself is LoreCore's `story(at:)`; the group share card uses the same list.

// MARK: - The route with faces

struct SharedRouteList: View {
    let display: SharedNightDisplay
    /// On the dark share card: serif names, fixed sizes, no header.
    var onCard = false
    /// The card's room: later stops become "+N more stops".
    var maxStops: Int? = nil
    /// Your own night's page: "I was there", and Edit and Undo on a stop just added. Nil elsewhere.
    var actions: SharedRouteActions? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shownStops: [(index: Int, stop: OverlapStop)] {
        let all = Array(display.stops.enumerated()).map { (index: $0.offset, stop: $0.element) }
        guard let maxStops else { return all }
        return Array(all.prefix(maxStops))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: onCard ? 6 : Theme.spaceMD) {
            if !onCard {
                // The night page's own section heading (main's #218), so both routes look alike.
                SimpleSectionHeading(title: "The route")
            }
            ForEach(shownStops, id: \.stop.id) { item in
                let story = display.story(at: item.index)
                ForEach(Array(story.filter { !$0.isStopCaption }.enumerated()), id: \.offset) { _, event in
                    storyLine(event)
                }
                SharedRouteRow(display: display, stop: item.stop,
                               caption: story.first(where: \.isStopCaption).map { $0.text(names: display.names($0)) },
                               onCard: onCard, stacked: typeSize.isAccessibilitySize && !onCard,
                               actions: onCard ? nil : actions)
            }
            if let maxStops, display.stops.count > maxStops {
                Text("+\(display.stops.count - maxStops) more stops")
                    .font(.system(size: 10, weight: .medium)).foregroundColor(GroupCardInk.muted)
            }
        }
        .animation(actions == nil ? nil : OverlapMotion.animation(reduceMotion), value: display)
    }

    /// One grey line between stops, with the face of whoever it's about.
    private func storyLine(_ event: NightStoryEvent) -> some View {
        let people = event.people.compactMap { display.person($0) }
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            OverlapFaceStack(people: Array(people.prefix(3)), display: display, size: onCard ? 12 : 16)
                .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 4 }
            Text(event.text(names: display.names(event)))
                .font(onCard ? .system(size: 10) : Theme.caption)
                .foregroundColor(onCard ? GroupCardInk.muted : Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, onCard ? 64 : (typeSize.isAccessibilitySize ? 0 : 96))
    }
}

/// One stop: its time, a ring (a dashed one for stops you weren't at), its name and kind or
/// caption, and the faces that were there. VoiceOver: "Pacha, 1:15 AM, with Sam and Maya".
private struct SharedRouteRow: View {
    let display: SharedNightDisplay
    let stop: OverlapStop
    /// "Sam kept going", "Sam and Ben started here".
    let caption: String?
    let onCard: Bool
    /// At accessibility sizes: the time above the name, and faces wrapping below.
    let stacked: Bool
    var actions: SharedRouteActions? = nil

    private var mine: Bool { display.isMine(stop) }

    var body: some View {
        if let change = actions?.onFaces(stop) {
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceXS))
                : AnyLayout(HStackLayout(alignment: .top, spacing: Theme.spaceSM))
            layout {
                words.frame(maxWidth: .infinity, alignment: .leading)
                Button { FaceliftHaptics.play(.open); change() } label: {
                    HStack(spacing: 5) {
                        facesHere
                        PlaceFacesMore()
                    }
                    .frame(minWidth: Theme.minTarget, alignment: stacked ? .leading : .trailing)
                    // A full target that takes no more room than the faces do.
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                    .padding(.vertical, -10)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(PlacePeople.spoken(stop.name, names: display.people(at: stop).filter { !$0.isMe }.map(\.firstName)))
                .accessibilityHint(PlaceFaces.hint)
                .accessibilityIdentifier("place.faces")
            }
        } else {
            words
        }
    }

    private var words: some View {
        // The buttons are elements of their own, after the stop.
        VStack(alignment: .leading, spacing: 0) {
            if !stop.isPrivatePlace, let map = actions?.onMap(stop) {
                row.contentShape(Rectangle())
                    .modifier(NightStopTap(isOn: map.isOn,
                                           spoken: [display.accessibilityLabel(for: stop), caption].compactMap { $0 }.joined(separator: ", "),
                                           maps: mapsURL(stop.name, area: stop.area), inset: stacked ? 0 : 96, toggle: map.toggle))
            } else {
                row
            }
            if let actions {
                SharedRouteStopActions(stop: stop, actions: actions)
                    // Under the stop's name.
                    .padding(.leading, stacked ? 0 : (mine ? 96 : 108))
            }
        }
    }

    private var row: some View {
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    time
                    names
                    faces
                }
            } else {
                HStack(alignment: .top, spacing: onCard ? 8 : 10) {
                    time.frame(width: onCard ? 48 : 64, alignment: .trailing)
                    ring.padding(.top, onCard ? 3 : 4)
                    names.padding(.leading, mine ? 0 : (onCard ? 8 : 12))
                    Spacer(minLength: Theme.spaceSM)
                    faces
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display.accessibilityLabel(for: stop))
        .accessibilityValue(caption ?? "")
    }

    @ViewBuilder private var time: some View {
        if let t = stop.timeMinutes {
            Text(sharedNightClock(t))
                .font(onCard ? .system(size: 9, weight: .semibold) : Theme.caption.weight(.semibold))
                .foregroundColor(onCard ? (mine ? GroupCardInk.roseLight : GroupCardInk.muted)
                                        : (mine ? Theme.accent : Theme.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(" ").font(Theme.caption)
        }
    }

    private var ring: some View {
        Circle()
            .strokeBorder(mine ? (onCard ? GroupCardInk.roseLight : Theme.accent) : (onCard ? GroupCardInk.muted : Theme.textSecondary),
                          style: StrokeStyle(lineWidth: 2, dash: mine ? [] : [2, 2]))
            .frame(width: onCard ? 9 : 12, height: onCard ? 9 : 12)
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if stop.isPrivatePlace {
                    Image(systemName: "lock").font(Theme.caption)
                        .foregroundColor(onCard ? GroupCardInk.muted : Theme.textSecondary)
                }
                Text(stop.name)
                    .font(nameFont)
                    .foregroundColor(onCard ? (mine ? GroupCardInk.cream : GroupCardInk.muted) : (mine ? Theme.text : Theme.textSecondary))
                    .lineLimit(onCard ? 1 : nil)
                    .minimumScaleFactor(onCard ? 0.7 : 1)
                    .fixedSize(horizontal: false, vertical: !onCard)
            }
            if let caption {
                Text(caption)
                    .font(onCard ? .system(size: 9) : Theme.caption)
                    .foregroundColor(onCard ? GroupCardInk.muted : Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !onCard, let kind = stop.kindLine {
                Label(kind,
                      systemImage: stop.isPrivatePlace ? "party.popper" : stop.category.icon)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
    }

    private var nameFont: Font {
        if onCard { return .system(size: mine ? 20 : 15, weight: .regular, design: .serif).italic() }
        return mine ? Theme.body.weight(.semibold) : Theme.body
    }

    /// The faces that were there, at most 4 and "+N". None when everyone was everywhere: then the
    /// faces show once, at the top.
    @ViewBuilder private var faces: some View {
        if actions?.onFaces(stop) == nil, display.pathsDiffer || actions?.keepsFaces == true { facesHere }
    }

    private var facesHere: some View {
        Group {
            let f = display.faces(at: stop)
            let size: CGFloat = onCard ? 18 : 24
            if stacked {
                WrapHStack(spacing: Theme.spaceXS) {
                    ForEach(f.shown) { p in
                        OverlapFace(initials: overlapInitials(p), avatarUrl: p.avatarUrl,
                                    colorIndex: display.people.firstIndex(of: p) ?? 0, size: 32)
                    }
                    if f.more > 0 { moreBadge(f.more, size: 32) }
                }
            } else {
                HStack(spacing: -size * 0.3) {
                    OverlapFaceStack(people: f.shown, display: display, size: size)
                    if f.more > 0 { moreBadge(f.more, size: size).padding(.leading, size * 0.3 + 2) }
                }
            }
        }
    }

    private func moreBadge(_ n: Int, size: CGFloat) -> some View {
        Text("+\(n)")
            .font(onCard ? .system(size: 9, weight: .semibold) : Theme.caption.weight(.semibold))
            .foregroundColor(onCard ? GroupCardInk.cream : Theme.textSecondary)
            .padding(.horizontal, 4)
            .frame(minWidth: size, minHeight: size)
            .background(Capsule().fill(onCard ? Color.white.opacity(0.12) : Theme.surface))
    }
}

// MARK: - Fixed inks for a route on a dark card

/// Fixed inks for the dark share card: Theme's dark values, the same as #185's `CardInk`. Fold
/// into `CardInk` once #185 lands (same names, same values).
enum GroupCardInk {
    static let night = Color(hex: "12100E")
    static let cream = Color(hex: "F3EEE6")
    static let muted = Color(hex: "A69C92")
    static let roseLight = Color(hex: "F2A8B4")
}
