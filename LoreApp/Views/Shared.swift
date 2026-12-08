import SwiftUI

struct SectionLabel: View {
    let n: Int
    let unit: String
    var body: some View {
        Text("\(n) \(unit.uppercased())")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 2)
            .padding(.vertical, Theme.spaceSM)
    }
}

struct ScorePill: View {
    let score: Double?
    let band: Band
    var small: Bool = false
    var body: some View {
        Text(score != nil ? String(format: "%.1f", score!) : "—")
            .font(.system(size: small ? 16 : 20, weight: .semibold, design: .serif))
            .foregroundColor(band.color)
            .frame(minWidth: small ? 40 : 50)
            .padding(.vertical, small ? 3 : 6)
            .background(band.color.opacity(0.08))
            .cornerRadius(Theme.radiusMD)
    }
}

struct Chip: View {
    let name: String
    let icon: String
    let highlight: Bool
    var body: some View {
        HStack(spacing: Theme.spaceXS) {
            Image(systemName: icon).font(.system(size: 10))
                .foregroundColor(highlight ? Theme.accent : Theme.textSecondary)
            Text(name).font(.system(size: 11.5, weight: .medium))
            if highlight {
                Image(systemName: "star.fill").font(.system(size: 8)).foregroundColor(Theme.accent)
            }
        }
        .foregroundColor(Theme.text)
        .padding(.horizontal, Theme.spaceSM).padding(.vertical, 3)
        .background(highlight ? Theme.accentWash : Theme.background)
        .overlay(Capsule().stroke(highlight ? Theme.accent : Theme.border, lineWidth: 1))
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
                .foregroundColor(Theme.textSecondary)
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
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(disabled ? Theme.border : Theme.accent)
                .foregroundColor(disabled ? Theme.textSecondary : Theme.onAccent)
                .cornerRadius(Theme.radiusLG)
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
            .foregroundColor(Theme.text)
            .tint(Theme.accent)
            .padding(Theme.spaceMD)
            .background(Theme.surface)
            .cornerRadius(Theme.radiusMD)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
    }
}

struct FieldLabel: View {
    let label: String
    var body: some View {
        Text(label).font(.system(size: 12.5, weight: .semibold)).foregroundColor(Theme.text)
    }
}

struct ProgressDots: View {
    let done: Int
    let total: Int
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<total, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3)
                    .fill(i < done ? Theme.accent : Theme.border)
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
                        Image(systemName: "arrow.left").foregroundColor(Theme.text)
                            .frame(width: 34, height: 34).background(Theme.surface).clipShape(Circle())
                    }
                } else { Spacer().frame(width: 34) }
                Spacer()
                if let onClose = onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark").foregroundColor(Theme.textSecondary)
                            .frame(width: 34, height: 34).background(Theme.surface).clipShape(Circle())
                    }
                }
            }
            .padding(.bottom, 6)
            Text(title)
                .font(.system(size: 24, weight: .semibold, design: .serif))
                .foregroundColor(Theme.text)
            if let sub = sub {
                Text(sub).font(.system(size: 13)).foregroundColor(Theme.textSecondary)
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
