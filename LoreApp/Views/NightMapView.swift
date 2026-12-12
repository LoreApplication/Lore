import SwiftUI
import UIKit
import LoreCore

// The night map (behind `FeatureFlags.overlappingNights`, off): one coloured line per person,
// top to bottom through the night's stops, joining where people met up and splitting where
// someone left. Opened from the "Night map" row on your night page, only when paths differ. The
// layout is LoreCore's `NightLanes`; this file draws it with Canvas, one row per stop, so each
// row grows with its text at large sizes. At accessibility sizes the lines give way to a text
// list, and VoiceOver always reads each person's path as text.

// MARK: - How the lines look

/// The lines' look: the app page and the dark share card differ.
struct NightLanesStyle {
    var unit: CGFloat = 12
    var lineWidth: CGFloat = 4.5
    var faceSize: CGFloat = 22
    /// Where the station sits in a row, from its top.
    var stationY: CGFloat = 40
    var lineColor: (Int) -> Color = { OverlapPalette.line($0) }
    var casing: Color = Theme.background
    var stationFill: Color = Theme.surface
    var stationInk: Color = Theme.text
    var endLabel: Color = Theme.textSecondary

    /// The share card: light lines on the dark night, paper stations.
    static let card = NightLanesStyle(unit: 11, lineWidth: 4, faceSize: 20, stationY: 30,
                                      lineColor: { OverlapPalette.cardLine($0) },
                                      casing: Color(hex: "1B1220"), stationFill: Color(hex: "FBF8F4"),
                                      stationInk: Color(hex: "12100E"), endLabel: Color(hex: "C4B8BE"))
}

/// One row's slice of the map: lines in from the row above, the station, lines out to the row
/// below, faces where a line starts and a short bar where it ends ("home").
struct NightLanesRowCanvas: View {
    let lanes: NightLanes
    let row: Int
    let display: SharedNightDisplay
    var style = NightLanesStyle()

    var body: some View {
        Canvas { context, size in
            draw(&context, size: size)
        }
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        let cx = size.width / 2
        let y = style.stationY
        let h = size.height
        func X(_ u: Double) -> CGFloat { cx + CGFloat(u) * style.unit }
        guard lanes.points.indices.contains(row) else { return }

        var lines: [(path: Path, color: Color)] = []
        var faces: [(point: CGPoint, lane: NightLanes.Lane)] = []
        var ends: [(point: CGPoint, color: Color)] = []

        for point in lanes.points[row] {
            let lane = lanes.lanes[point.lane]
            let color = style.lineColor(lane.colorIndex)
            let x = X(point.x)
            var path = Path()
            if let prev = lanes.point(lane: point.lane, row: row - 1) {
                let top = CGPoint(x: (X(prev.x) + x) / 2, y: 0)
                path.move(to: top)
                path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: top.x, y: y * 0.55),
                              control2: CGPoint(x: x, y: y * 0.45))
            } else {
                // The line starts here: a face above and beside the station, curving in.
                let side: Double = point.x >= 0 ? 1 : -1
                let face = CGPoint(x: X(point.x * 1.6 + side * 0.9), y: max(style.faceSize / 2 + 1, y - 26))
                path.move(to: face)
                path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: face.x, y: face.y + (y - face.y) * 0.6),
                              control2: CGPoint(x: x, y: face.y + (y - face.y) * 0.4))
                faces.append((face, lane))
            }
            if let next = lanes.point(lane: point.lane, row: row + 1) {
                let bottom = CGPoint(x: (x + X(next.x)) / 2, y: h)
                path.addCurve(to: bottom, control1: CGPoint(x: x, y: y + (h - y) * 0.45),
                              control2: CGPoint(x: bottom.x, y: y + (h - y) * 0.55))
            } else if row < lanes.rowCount - 1 {
                // Their night ends before the last stop: a short bar, like the end of a line.
                let end = CGPoint(x: x - CGFloat(point.x >= 0 ? -1 : 1) * style.unit * 1.2,
                                  y: min(h - 4, y + 26))
                path.addCurve(to: end, control1: CGPoint(x: x, y: y + 12), control2: CGPoint(x: end.x, y: end.y - 10))
                ends.append((end, color))
            }
            lines.append((path, color))
        }

        let stroke = StrokeStyle(lineWidth: style.lineWidth, lineCap: .round)
        let casing = StrokeStyle(lineWidth: style.lineWidth * 1.9, lineCap: .round)
        for line in lines { context.stroke(line.path, with: .color(style.casing), style: casing) }
        for line in lines { context.stroke(line.path, with: .color(line.color), style: stroke) }
        for end in ends {
            var bar = Path()
            bar.move(to: CGPoint(x: end.point.x - style.lineWidth * 1.9, y: end.point.y))
            bar.addLine(to: CGPoint(x: end.point.x + style.lineWidth * 1.9, y: end.point.y))
            context.stroke(bar, with: .color(end.color), style: StrokeStyle(lineWidth: style.lineWidth * 0.85, lineCap: .round))
        }

        // The station: a capsule across everyone who was there.
        let span = lanes.station(row: row)
        let capH = style.lineWidth * 3.1
        let a = X(span.lowerBound), b = X(span.upperBound)
        let rect = CGRect(x: a - capH / 2, y: y - capH / 2, width: b - a + capH, height: capH)
        let capsule = Path(roundedRect: rect, cornerRadius: capH / 2)
        context.fill(capsule, with: .color(style.stationFill))
        context.stroke(capsule, with: .color(style.stationInk), lineWidth: style.lineWidth * 0.5)

        for face in faces {
            let r = style.faceSize / 2
            let circle = Path(ellipseIn: CGRect(x: face.point.x - r, y: face.point.y - r,
                                                width: style.faceSize, height: style.faceSize))
            context.fill(circle, with: .color(OverlapPalette.face(face.lane.colorIndex)))
            context.stroke(circle, with: .color(style.lineColor(face.lane.colorIndex)), lineWidth: 1.5)
            let initial = display.person(face.lane.id).map(overlapInitials) ?? String(face.lane.name.prefix(1))
            context.draw(Text(initial)
                            .font(.system(size: style.faceSize * 0.48, weight: .semibold, design: .serif))
                            .foregroundColor(OverlapPalette.onFace),
                         at: face.point)
        }
    }
}

/// The whole map: a row per stop with the lines on the left and the stop on the right. VoiceOver
/// reads it as one element: each person's path as text.
struct NightLanesMap: View {
    let display: SharedNightDisplay
    let lanes: NightLanes
    var style = NightLanesStyle()
    /// The share card's fixed row height; nil lets each row grow with its text.
    var rowHeight: CGFloat? = nil
    var onCard = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(display.stops.enumerated()), id: \.element.id) { row, stop in
                HStack(alignment: .top, spacing: Theme.spaceSM) {
                    NightLanesRowCanvas(lanes: lanes, row: row, display: display, style: style)
                        .frame(width: columnWidth)
                        .frame(maxHeight: .infinity)
                    label(stop, row: row)
                        .padding(.top, style.stationY - (onCard ? 18 : 26))
                        .padding(.bottom, onCard ? 4 : Theme.spaceLG)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: rowHeight ?? 76, maxHeight: rowHeight)
                .fixedSize(horizontal: false, vertical: rowHeight == nil)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Night map")
        .accessibilityValue(display.pathsAccessibilityText)
    }

    /// Wide enough for the furthest line, its face and its end bar.
    private var columnWidth: CGFloat {
        CGFloat(max(2.5, lanes.maxReach * 1.6 + 1.6)) * style.unit * 2 + style.faceSize
    }

    @ViewBuilder private func label(_ stop: SharedNightStop, row: Int) -> some View {
        let mine = stop.peopleIds.contains(display.meId)
        VStack(alignment: .leading, spacing: 2) {
            if let t = stop.timeMinutes {
                Text(sharedNightClock(t))
                    .font(onCard ? .system(size: 10, weight: .semibold) : Theme.caption)
                    .foregroundColor(onCard ? Color(hex: "F2A8B4") : Theme.accent)
            }
            HStack(spacing: 6) {
                Text(stop.name)
                    .font(onCard ? .system(size: 19, weight: .regular, design: .serif).italic()
                                 : Theme.body.weight(.semibold))
                    .foregroundColor(onCard ? Color(hex: "F3EEE6") : (mine ? Theme.text : Theme.textSecondary))
                    .lineLimit(onCard ? 1 : nil)
                    .minimumScaleFactor(onCard ? 0.6 : 1)
                    .fixedSize(horizontal: false, vertical: !onCard)
                if !mine, let by = stop.addedBy.flatMap({ display.person($0) }), !by.isMe {
                    Text("\(by.firstName)'s")
                        .font(onCard ? .system(size: 9, weight: .medium) : Theme.caption)
                        .foregroundColor(onCard ? Color(hex: "C4B8BE") : Theme.textSecondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .overlay(Capsule().stroke(onCard ? Color(hex: "C4B8BE").opacity(0.5) : Theme.border, lineWidth: 1))
                }
            }
            if !onCard {
                let here = display.people(at: stop)
                HStack(spacing: 6) {
                    OverlapFaceStack(people: Array(here.prefix(4)), display: display, size: 20)
                    Text(caption(stop, row: row))
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// "Sam and you · Ben went home".
    private func caption(_ stop: SharedNightStop, row: Int) -> String {
        ([display.caption(for: stop)] + lanes.notes(row: row)).filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - The night map screen

/// From the "Night map" row on your night page. Its legend doubles as the verdict: each person's
/// face, their line's colour and their rank chip (top-5 rule).
struct NightMapView: View {
    let display: SharedNightDisplay
    @Binding var isPresented: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var cardImage: ShareImage?

    private var lanes: NightLanes { NightLanes(display) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    VStack(alignment: .leading, spacing: Theme.spaceXS) {
                        Text("THE NIGHT MAP").font(Theme.caption).fontWeight(.bold).tracking(1.2)
                            .foregroundColor(Theme.textSecondary)
                        Text(display.peopleLine).font(Theme.display).foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text("Lines join where you met up and split where someone left.")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    NightMapLegend(display: display, lanes: lanes)
                    if typeSize.isAccessibilitySize {
                        NightPathsList(display: display, lanes: lanes)
                    } else {
                        NightLanesMap(display: display, lanes: lanes)
                    }
                    Text("Each line is that person's own night.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(formatDateLabel(display.date))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.textSecondary)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { cardImage = GroupShareCard.render(display) } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share the night, from all of us")
                }
            }
            .sheet(item: $cardImage) { item in ShareSheet(items: [item.image]) }
        }
    }
}

/// An image on its way to the share sheet.
struct ShareImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// Faces with their line colour and rank: the map's legend and the verdict in one. "+3 more" for
/// people without a lane, and "Someone else who was there" for private copies.
struct NightMapLegend: View {
    let display: SharedNightDisplay
    let lanes: NightLanes
    var onCard = false

    var body: some View {
        WrapHStack(spacing: Theme.spaceMD) {
            ForEach(lanes.lanes) { lane in
                if let p = display.person(lane.id) { entry(p, lane: lane) }
            }
            if let more = lanes.moreLabel {
                Text(more).font(Theme.caption).fontWeight(.semibold)
                    .foregroundColor(onCard ? Color(hex: "F3EEE6") : Theme.text)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .overlay(Capsule().stroke(onCard ? Color(hex: "C4B8BE") : Theme.border, lineWidth: 1))
                    .accessibilityLabel("\(lanes.hidden.count) more: \(sharedNightNameList(lanes.hidden.map(\.firstName)))")
            }
            if display.anonymousCount > 0 {
                VStack(spacing: 4) {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 26)).foregroundColor(onCard ? Color(hex: "C4B8BE") : Theme.textSecondary)
                    Text("Someone else").font(Theme.caption)
                        .foregroundColor(onCard ? Color(hex: "C4B8BE") : Theme.textSecondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Someone else who was there")
            }
        }
        .padding(Theme.spaceLG)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radiusLG)
            .fill(onCard ? Color.black.opacity(0.35) : Theme.accentWash))
    }

    private func entry(_ p: SharedNightPerson, lane: NightLanes.Lane) -> some View {
        VStack(spacing: 4) {
            OverlapFace(initials: overlapInitials(p), avatarUrl: onCard ? nil : p.avatarUrl,
                        colorIndex: lane.colorIndex, size: onCard ? 34 : 40)
            Capsule().fill(onCard ? OverlapPalette.cardLine(lane.colorIndex) : OverlapPalette.line(lane.colorIndex))
                .frame(width: 24, height: 4)
            Text(p.shownName).font(Theme.caption).fontWeight(.semibold)
                .foregroundColor(onCard ? Color(hex: "F3EEE6") : Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let chip = p.rankChip {
                Text(chip)
                    .font(chip == "Ranked" ? Theme.caption : .system(.title3, design: .serif, weight: .semibold))
                    .foregroundColor(onCard ? (p.isMe ? Color(hex: "F2A8B4") : Color(hex: "F3EEE6"))
                                            : (p.isMe ? Theme.accent : Theme.text))
                if chip != "Ranked", let of = p.rankedNightCount, !onCard {
                    Text("of \(of)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
            }
        }
        .frame(minWidth: 64)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(overlapRankAccessibility(p))
    }
}

/// At accessibility sizes: each person's path as a line of text, with their colour.
struct NightPathsList: View {
    let display: SharedNightDisplay
    let lanes: NightLanes

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            ForEach(Array(display.people.enumerated()), id: \.element.id) { i, p in
                HStack(alignment: .top, spacing: Theme.spaceSM) {
                    Capsule().fill(OverlapPalette.line(i)).frame(width: 6, height: 28)
                        .accessibilityHidden(true)
                    Text(display.pathLines[i])
                        .font(Theme.body).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - The group share card: "The night, from all of us"

/// Share card A's Night mode with the night map as its hero: the date and how many of you, the
/// title, the lines, and the legend with ranks (top-5 rule). The personal card is unchanged; this
/// one stands alone until #185's card code (`CardInk`, grain) lands, when it should use those.
struct GroupShareCard: View {
    let display: SharedNightDisplay

    /// The card in points; rendered at 3x (1080x1920).
    static let size = CGSize(width: 360, height: 640)

    var body: some View {
        let lanes = NightLanes(display)
        ZStack(alignment: .topLeading) {
            background
            VStack(alignment: .leading, spacing: 10) {
                Text("lore.")
                    .font(.system(size: 30, weight: .regular, design: .serif).italic())
                    .foregroundColor(Color(hex: "F3EEE6"))
                Text("\(formatDateLabel(display.date).uppercased()) · \(display.people.count) OF US")
                    .font(.system(size: 10, weight: .semibold)).tracking(1.2)
                    .foregroundColor(Color(hex: "F2A8B4"))
                Text("The night,\nfrom all of us")
                    .font(.system(size: 34, weight: .semibold, design: .serif))
                    .foregroundColor(Color(hex: "F3EEE6"))
                    .lineSpacing(-4)
                    .fixedSize(horizontal: false, vertical: true)
                NightLanesMap(display: display, lanes: lanes, style: .card,
                              rowHeight: rowHeight(lanes), onCard: true)
                    .padding(.top, 6)
                Spacer(minLength: 0)
                NightMapLegend(display: display, lanes: lanes, onCard: true)
            }
            .padding(EdgeInsets(top: 44, leading: 24, bottom: 30, trailing: 24))
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        .environment(\.colorScheme, .dark)
        .environment(\.dynamicTypeSize, .large)
    }

    /// Rows share the space the map has, up to 56 points each.
    private func rowHeight(_ lanes: NightLanes) -> CGFloat {
        let rows = CGFloat(max(1, lanes.rowCount))
        return min(56, 300 / rows)
    }

    private var background: some View {
        ZStack {
            Color(hex: "12100E")
            RadialGradient(colors: [Color(hex: "5A2A6E").opacity(0.75), .clear],
                           center: UnitPoint(x: 0.25, y: 0.25), startRadius: 0, endRadius: 360)
            RadialGradient(colors: [Color(hex: "C23B56").opacity(0.35), .clear],
                           center: UnitPoint(x: 0.95, y: 0.7), startRadius: 0, endRadius: 320)
        }
    }

    /// The card as an image for the share sheet.
    @MainActor
    static func render(_ display: SharedNightDisplay) -> ShareImage? {
        let renderer = ImageRenderer(content: GroupShareCard(display: display))
        renderer.scale = 3
        return renderer.uiImage.map { ShareImage(image: $0) }
    }
}
