import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): how much room the crawl has. "Room for" with a
// stepper, or no limit. It won't go under who's already going (`CrawlCapRules`): lowering the room
// never takes anyone off. More room, or no limit, moves people up from the waitlist by themselves.
//
// The number here is the host's own setting, the one a guest reads once as "Room for 12". Nothing
// on this sheet counts who's left (G1).

struct CrawlCapSheet: View {
    /// The room there is now. Nil: no limit.
    let cap: Int?
    /// How many are going, as far as the host may know: the floor.
    let going: Int
    /// Done, with what was picked. Nil: no limit.
    let onDone: (Int?) -> Void

    @State private var limited: Bool
    @State private var room: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    private let range: ClosedRange<Int>?

    init(cap: Int?, going: Int, onDone: @escaping (Int?) -> Void) {
        self.cap = cap
        self.going = going
        self.onDone = onDone
        let range = CrawlCapRules.range(going: going)
        self.range = range
        _limited = State(initialValue: cap != nil && range != nil)
        _room = State(initialValue: CrawlCapRules.start(cap: cap, going: going) ?? cap ?? CrawlCapRules.usual)
    }

    private var picked: Int? { limited && range != nil ? room : nil }
    private var atFloor: Bool { limited && range.map { room <= $0.lowerBound && going > CrawlRules.minCap } ?? false }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LNSheetHeader(kicker: CrawlRSVPCopy.roomKicker, title: limited ? CrawlRSVPCopy.roomTitle : CrawlRSVPCopy.noLimitOnRoom)
                if let range {
                    if limited { stepper(range).padding(.bottom, 10) }
                    Toggle(isOn: Binding(get: { !limited }, set: { limited = !$0; FaceliftHaptics.selection() })) {
                        Text(CrawlRSVPCopy.noLimit).scaledFont(size: 16, weight: .semibold).foregroundColor(LN.text)
                    }
                    .tint(Theme.accent)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 6)
                    .accessibilityIdentifier("crawl.room.noLimit")
                }
                Text(atFloor ? CrawlRSVPCopy.roomFloor : CrawlRSVPCopy.roomLine)
                    .scaledFont(size: 13.5).foregroundColor(LN.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6).padding(.top, 8).padding(.bottom, 16)
                LNButton(title: CrawlRSVPCopy.roomDone, disabled: false, glow: false) { onDone(picked) }
                    .accessibilityIdentifier("crawl.room.done")
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
    }

    /// Less, the number, more. One adjustable thing to VoiceOver.
    private func stepper(_ range: ClosedRange<Int>) -> some View {
        HStack(spacing: 0) {
            step("minus", CrawlRSVPCopy.roomLess, enabled: room > range.lowerBound) { room = max(range.lowerBound, room - 1) }
            Text(String(room)).lnSerif(64).foregroundColor(LN.text)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity)
                .contentTransition(.numericText())
            step("plus", CrawlRSVPCopy.roomMore, enabled: room < range.upperBound) { room = min(range.upperBound, room + 1) }
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CrawlRSVPCopy.room(room))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: room = min(range.upperBound, room + 1)
            case .decrement: room = max(range.lowerBound, room - 1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("crawl.room.stepper")
    }

    private func step(_ systemImage: String, _ label: String, enabled: Bool, _ change: @escaping () -> Void) -> some View {
        Button {
            FaceliftHaptics.selection()
            change()
        } label: {
            Image(systemName: systemImage).font(.system(size: 20, weight: .semibold)).foregroundColor(LN.text)
                .frame(width: 60, height: 60)
                .background(Circle().fill(LN.fill))
                .contentShape(Circle())
        }
        .buttonStyle(WeekPressStyle(scale: 0.94))
        .disabled(!enabled).opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}
