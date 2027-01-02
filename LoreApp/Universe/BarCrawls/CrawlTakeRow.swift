import SwiftUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): everyone's take on the crawl. "How was the crawl?"
// is one tap (Loved, Fine, Meh, the App Clip's own gut), then a favorite stop if you have one.
//
// Someone else's Fine or Meh is never drawn: their row says they "added their side"
// (`CrawlRecapCopy.side`, the rule in NightTakes.swift), and the words arrive here already
// written, so there's no gut on this side to draw. No score, no rank, and no count of anyone.

/// "How was the crawl?": the three guts, and once one is picked, the crawl's bars to pick a favorite from.
struct CrawlTakeAsk: View {
    let content: CrawlRecapContent
    var working = false
    /// A gut and a favorite stop's id. A tap on the favorite that's already picked takes it off.
    let onGive: (ClipGut, String?) -> Void
    /// "Done", once they've said. Nil: nothing to close (they haven't said yet).
    var onDone: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var mine: ClipGut? { content.guts.first(where: \.isPicked)?.gut }
    private var favorite: String? { content.stopChoices.first(where: \.isPicked)?.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(CrawlRecapCopy.ask)
                .font(WeekType.serif(28, .title)).tracking(-0.4).foregroundColor(WeekDark.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            WeekType.row(typeSize, spacing: 10) {
                ForEach(content.guts) { gut in
                    choice(gut.title, isPicked: gut.isPicked, id: "crawl.recap.gut." + gut.id) {
                        onGive(gut.gut, favorite)
                    }
                }
            }
            .padding(.top, 14)
            if let ask = content.favoriteAsk, let mine {
                Text(ask).scaledFont(size: 15.5, weight: .semibold).foregroundColor(WeekDark.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 20)
                CrawlFlow(spacing: 10) {
                    ForEach(content.stopChoices) { stop in
                        choice(stop.name, isPicked: stop.isPicked, id: "crawl.recap.favorite." + stop.id) {
                            onGive(mine, stop.isPicked ? nil : stop.id)
                        }
                    }
                }
                .padding(.top, 10)
            }
            if let onDone, mine != nil {
                WeekPill(title: CrawlRecapCopy.done, fill: Color.white.opacity(0.14), ink: .white, action: onDone)
                    .padding(.top, 18)
                    .accessibilityIdentifier("crawl.recap.take.done")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(working).opacity(working ? 0.7 : 1)
    }

    private func choice(_ title: String, isPicked: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button {
            FaceliftHaptics.answer()
            action()
        } label: {
            HStack(spacing: 8) {
                if isPicked {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).accessibilityHidden(true)
                }
                Text(title).scaledFont(size: 15.5, weight: .semibold)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundColor(isPicked ? CrawlHostBadge.ink : .white)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .frame(minHeight: 48)
            .background(isPicked ? CrawlHostBadge.peach : Color.white.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(WeekPressStyle(scale: 0.97))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// One person's side, as a row: their face and one line. "Sam loved it. Favorite: Smalls",
/// "Ava added their side." Your own is read back to you, with a way to change it.
struct CrawlTakeRow: View {
    let person: CrawlPerson
    let text: String
    /// "Change", on your own row.
    var onChange: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            MatteFace(id: person.id, name: person.name, photoURL: person.avatarURL.flatMap { URL(string: $0) }, size: 34, ring: false)
                .accessibilityHidden(true)
            WeekType.row(typeSize, spacing: 12) {
                Text(text).scaledFont(size: 15.5).foregroundColor(WeekDark.text)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let onChange {
                    Button(action: onChange) {
                        Text(CrawlRecapCopy.change).scaledFont(size: 14.5, weight: .semibold).foregroundColor(WeekDark.body)
                            .underline()
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(WeekPressStyle(scale: 0.97))
                    .accessibilityIdentifier("crawl.recap.take.change")
                }
            }
        }
        .frame(minHeight: 44)
        // At the biggest text a line is taller than the row's own height: the rows still need air between them.
        .padding(.vertical, typeSize.isAccessibilitySize ? 9 : 0)
    }
}

/// Lays its children out in rows, left to right, starting a new row when the next doesn't fit:
/// the crawl's bars as buttons, however long their names and however big the text.
struct CrawlFlow: Layout {
    var spacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, in: width)
        let widest = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? widest, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(subviews, in: bounds.width) {
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: bounds.minX + item.x, y: bounds.minY + row.y), anchor: .topLeading,
                                           proposal: ProposedViewSize(width: item.size.width, height: item.size.height))
            }
        }
    }

    private struct Row {
        var items: [(index: Int, x: CGFloat, size: CGSize)] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (index, subview) in subviews.enumerated() {
            // A name longer than the row wraps inside its own button.
            let size = subview.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            let x = row.items.isEmpty ? 0 : row.width + spacing
            if !row.items.isEmpty, x + size.width > width {
                rows.append(row)
                row = Row(y: row.y + row.height + spacing)
                row.items.append((index, 0, size))
                row.width = size.width
                row.height = size.height
            } else {
                row.items.append((index, x, size))
                row.width = x + size.width
                row.height = max(row.height, size.height)
            }
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}
