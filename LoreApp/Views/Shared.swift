import SwiftUI

struct SectionLabel: View {
    let n: Int
    let unit: String
    var body: some View {
        Text("\(n) \(unit.uppercased())")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(Theme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 2)
            .padding(.vertical, 8)
    }
}

struct ScorePill: View {
    let score: Double?
    let band: Band
    var small: Bool = false
    /// When true the number is replaced by the band label (Loved it / It was fine / Not great).
    var hidden: Bool = false
    var body: some View {
        if hidden {
            Text(score != nil ? band.label : "—")
                .font(.system(size: small ? 11.5 : 12.5, weight: .semibold))
                .foregroundColor(band.color)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(minWidth: small ? 40 : 50, minHeight: small ? 24 : 32)
                .background(band.color.opacity(0.08))
                .cornerRadius(12)
        } else {
            Text(score != nil ? String(format: "%.1f", score!) : "—")
                .font(.system(size: small ? 16 : 20, weight: .semibold, design: .serif))
                .foregroundColor(band.color)
                .frame(minWidth: small ? 40 : 50)
                .padding(.vertical, small ? 3 : 6)
                .background(band.color.opacity(0.08))
                .cornerRadius(12)
        }
    }
}

/// Small line telling the user how many more items unlock numeric scores on a list.
struct ScoreUnlockHint: View {
    let remaining: Int
    /// Plural noun for the list, e.g. "nights" or "spots".
    let unit: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock").font(.system(size: 10.5, weight: .semibold))
            Text("Rank \(remaining) more \(remaining == 1 ? String(unit.dropLast()) : unit) to unlock scores")
                .font(.system(size: 12))
        }
        .foregroundColor(Theme.wine)
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(Theme.blush)
        .clipShape(Capsule())
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Chip: View {
    let name: String
    let icon: String
    let highlight: Bool
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10))
                .foregroundColor(highlight ? Theme.amber : Theme.muted)
            Text(name).font(.system(size: 11.5, weight: .medium))
            if highlight {
                Image(systemName: "star.fill").font(.system(size: 8)).foregroundColor(Theme.amber)
            }
        }
        .foregroundColor(Theme.ink)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(highlight ? Color(hex: "FBF1DF") : Theme.paper)
        .overlay(Capsule().stroke(highlight ? Theme.amber : Theme.line, lineWidth: 1))
        .clipShape(Capsule())
    }
}

struct PlaceMeta: View {
    let area: String?
    let price: Int?
    var compact: Bool = false
    var body: some View {
        let bits = [area, priceStr(price).isEmpty ? nil : priceStr(price)].compactMap { $0 }
        if !bits.isEmpty {
            Text(bits.joined(separator: "  ·  "))
                .font(.system(size: compact ? 11 : 11.5))
                .foregroundColor(Theme.muted)
                .lineLimit(1)
        }
    }
}

struct PrimaryButton: View {
    let title: String
    var disabled: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(disabled ? Theme.line : Theme.rose)
                .foregroundColor(disabled ? Theme.muted : .white)
                .cornerRadius(14)
        }
        .disabled(disabled)
    }
}

struct AppTextField: View {
    let placeholder: String
    @Binding var text: String
    var body: some View {
        TextField(placeholder, text: $text)
            .font(.system(size: 15))
            .foregroundColor(Theme.ink)
            .tint(Theme.rose)
            .padding(12)
            .background(Color.white)
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
    }
}

struct FieldLabel: View {
    let label: String
    var body: some View {
        Text(label).font(.system(size: 12.5, weight: .semibold)).foregroundColor(Theme.ink)
    }
}

struct ProgressDots: View {
    let done: Int
    let total: Int
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<total, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3)
                    .fill(i < done ? Theme.rose : Theme.line)
                    .frame(height: 3.5)
            }
        }
    }
}

struct StepHeader: View {
    let title: String
    var sub: String? = nil
    var onBack: (() -> Void)? = nil
    var onClose: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                if let onBack = onBack {
                    Button(action: onBack) {
                        Image(systemName: "arrow.left").foregroundColor(Theme.ink)
                            .frame(width: 34, height: 34).background(Color.white).clipShape(Circle())
                    }
                } else { Spacer().frame(width: 34) }
                Spacer()
                if let onClose = onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark").foregroundColor(Theme.muted)
                            .frame(width: 34, height: 34).background(Color.white).clipShape(Circle())
                    }
                }
            }
            .padding(.bottom, 6)
            Text(title)
                .font(.system(size: 24, weight: .semibold, design: .serif))
                .foregroundColor(Theme.ink)
            if let sub = sub {
                Text(sub).font(.system(size: 13)).foregroundColor(Theme.muted)
            }
        }
        .padding(.bottom, 14)
    }
}

/// Minimal flow-layout wrapper for chip rows.
struct WrapHStack: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0; y += lineHeight + spacing; lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + lineHeight)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX, y: CGFloat = bounds.minY, lineHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX; y += lineHeight + spacing; lineHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
