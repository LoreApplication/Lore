import SwiftUI
import LoreCore

struct SectionLabel: View {
    let n: Int
    let unit: String
    var body: some View {
        Text("\(n) \(unit.uppercased())")
            .font(Theme.caption).fontWeight(.semibold)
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
    /// When true the number is replaced by the band label (Loved it / It was fine / Not great).
    var hidden: Bool = false
    var body: some View {
        pill.accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard let score else { return "Not scored yet" }
        return hidden ? band.label : "Score \(String(format: "%.1f", score)), \(band.label)"
    }

    @ViewBuilder private var pill: some View {
        if hidden {
            Text(score != nil ? band.label : "—")
                .font(Theme.caption).fontWeight(.semibold)
                .foregroundColor(band.color)
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(minWidth: small ? 40 : 50, minHeight: small ? 24 : 32)
                .background(band.color.opacity(0.08))
                .cornerRadius(Theme.radiusMD)
        } else {
            Text(score != nil ? String(format: "%.1f", score!) : "—")
                .font(Theme.score)
                .foregroundColor(band.color)
                .frame(minWidth: small ? 40 : 50)
                .padding(.vertical, small ? 3 : 6)
                .background(band.color.opacity(0.08))
                .cornerRadius(Theme.radiusMD)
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
            Image(systemName: "lock").font(Theme.caption).fontWeight(.semibold)
            Text("Rank \(remaining) more \(remaining == 1 ? String(unit.dropLast()) : unit) to unlock scores")
                .font(Theme.caption)
        }
        .foregroundColor(Theme.accent)
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(Theme.accentWash)
        .clipShape(Capsule())
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Chip: View {
    let name: String
    let icon: String
    let highlight: Bool
    var body: some View {
        HStack(spacing: Theme.spaceXS) {
            Image(systemName: icon).font(Theme.caption)
                .foregroundColor(highlight ? Theme.accent : Theme.textSecondary)
            Text(name).font(Theme.caption)
                .fixedSize(horizontal: false, vertical: true)
            if highlight {
                Image(systemName: "star.fill").font(Theme.caption).foregroundColor(Theme.accent)
            }
        }
        .foregroundColor(Theme.text)
        .padding(.horizontal, Theme.spaceSM).padding(.vertical, 3)
        .background(highlight ? Theme.accentWash : Theme.background)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(highlight ? Theme.accent : Theme.border, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct PlaceMeta: View {
    let area: String?
    let price: Int?
    var compact: Bool = false
    var body: some View {
        let line = placeMetaLine(area: area, price: price)
        if !line.isEmpty {
            // Non-breaking around the dot: the price never sits alone on its own line.
            Text(line)
                .font(Theme.caption)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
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
                .font(Theme.body).fontWeight(.semibold)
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
    /// Wraps long typed text onto up to three lines instead of scrolling it sideways.
    /// The placeholder wraps too (see `WrappingPlaceholder`) unless `singleLine` is set.
    var wraps: Bool = false
    /// Keeps the placeholder on one line, scaling it down instead of wrapping. For values that
    /// must not break mid-word, like an email address or a username ("you@example.com").
    /// What the person types still wraps at accessibility text sizes (see `typedTextWraps`), so a
    /// long address is never cut with "…".
    var singleLine: Bool = false
    /// What VoiceOver calls the field (and what a screenshot page can caption it with).
    /// Defaults to the placeholder.
    var label: String? = nil
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Whether typed text wraps onto more lines: always for `wraps`, and for `singleLine` fields
    /// at accessibility sizes only, where one line can't show a whole email ("maya.f@email.co…").
    /// Standard sizes keep the one-line field as before.
    static func typedTextWraps(wraps: Bool, singleLine: Bool, at size: DynamicTypeSize) -> Bool {
        wraps || (singleLine && size.isAccessibilitySize)
    }
    var body: some View {
        let multiline = AppTextField.typedTextWraps(wraps: wraps, singleLine: singleLine, at: typeSize)
        // The visible placeholder is drawn below; VoiceOver reads `label`, else the placeholder.
        TextField(placeholder, text: $text, prompt: Text(""), axis: multiline ? .vertical : .horizontal)
            .accessibilityLabel(appTextFieldAccessibilityLabel(label: label, placeholder: placeholder))
            // An email can need more than three lines at AX5 (about 12 characters a line), and
            // past the limit the field scrolls inside, so one-value fields get room for six.
            .lineLimit(!multiline ? 1...1 : (wraps ? 1...3 : 1...6))
            // A vertical-axis field takes Return as a newline. This is still a one-line value,
            // so Return reads "Done" and dismisses the keyboard instead. Only for `wraps`: a
            // `singleLine` field that wraps at XL keeps its caller's own Return key label, and its
            // Return still just dismisses the keyboard (the newline is dropped below).
            .modifier(ReturnDismisses(enabled: wraps) { focused = false })
            .focused($focused)
            // Every AppTextField holds one value, so no line break may get in: a Return typed
            // into a wrapping field is dropped (and dismisses the keyboard), and pasted
            // multi-line text is flattened onto one line. Saves flatten it again.
            .onChange(of: text) { old, new in
                guard new.contains(where: \.isNewline) else { return }
                if isReturnKeyPress(old: old, new: new) {
                    text = old
                    focused = false
                } else {
                    text = singleLineText(new)
                }
            }
            .modifier(WrappingPlaceholder(text: placeholder, isShown: text.isEmpty, wraps: !singleLine) {
                focused = true
            })
            // Typed text and placeholder follow the screen's text size (see `appFieldBody`).
            .font(appFieldBody(at: typeSize))
            .foregroundColor(Theme.text)
            .tint(Theme.accent)
            .padding(Theme.spaceMD)
            .background(Theme.surface)
            .cornerRadius(Theme.radiusMD)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.fieldBorder, lineWidth: 1))
    }
}

/// Gives a wrapping (vertical-axis) one-value field a "Done" Return key that dismisses the
/// keyboard. Off for one-line fields, so a caller's own `.submitLabel` / `.onSubmit` stand.
private struct ReturnDismisses: ViewModifier {
    let enabled: Bool
    let dismiss: () -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content.submitLabel(.done).onSubmit(dismiss)
        } else {
            content
        }
    }
}

/// A text field's placeholder drawn as SwiftUI Text behind the field, so at accessibility text
/// sizes it wraps and the field grows to fit it. UIKit's own placeholder stays one line tall and
/// is cut off (even on a vertical-axis field). At default sizes it fits on one line, so the
/// field's size doesn't change. Pair it with an empty `prompt:` on the TextField. Tapping the
/// placeholder's extra lines (below the field's own line) focuses the field.
struct WrappingPlaceholder: ViewModifier {
    let text: String
    let isShown: Bool
    /// False keeps the placeholder on one line, scaled down to fit instead of wrapping, so an
    /// address like "you@example.com" never breaks in the middle.
    var wraps: Bool = true
    var onTap: () -> Void = {}
    func body(content: Content) -> some View {
        ZStack(alignment: .topLeading) {
            if isShown {
                Text(text)
                    .foregroundColor(Color(uiColor: .placeholderText))
                    .lineLimit(wraps ? nil : 1)
                    .minimumScaleFactor(wraps ? 1 : 0.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
                    .accessibilityHidden(true)
            }
            content
        }
    }
}

struct FieldLabel: View {
    let label: String
    var body: some View {
        Text(label).font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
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
                        // 34pt circle, 44pt tap area (Apple's minimum).
                        Image(systemName: "arrow.left").foregroundColor(Theme.text)
                            .frame(width: 34, height: 34).background(Theme.surface).clipShape(Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Back")
                } else { Spacer().frame(width: 44) }
                Spacer()
                if let onClose = onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark").foregroundColor(Theme.textSecondary)
                            .frame(width: 34, height: 34).background(Theme.surface).clipShape(Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Close")
                }
            }
            .padding(.bottom, 6)
            Text(title)
                .font(Theme.display)
                .foregroundColor(Theme.text)
            if let sub = sub {
                Text(sub).font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
        .padding(.bottom, 14)
    }
}

/// Minimal flow-layout wrapper for chip rows. Each chip is offered at most the row's width,
/// so a long name truncates inside the row instead of running off-screen. The row-breaking
/// math is `chipRowLayout` in LoreCore (tested there).
struct WrapHStack: Layout {
    var spacing: CGFloat = 6

    private func rows(width: CGFloat?, subviews: Subviews) -> ChipRowLayout {
        let sizes = subviews.map { sub -> ChipSize in
            let size = sub.sizeThatFits(ProposedViewSize(width: width, height: nil))
            return ChipSize(width: Double(size.width), height: Double(size.height))
        }
        return chipRowLayout(sizes, maxWidth: width.map { Double($0) } ?? .infinity, spacing: Double(spacing))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = rows(width: proposal.width, subviews: subviews)
        return CGSize(width: proposal.width ?? CGFloat(result.width), height: CGFloat(result.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = rows(width: bounds.width, subviews: subviews)
        for (sub, frame) in zip(subviews, result.frames) {
            sub.place(at: CGPoint(x: bounds.minX + CGFloat(frame.x), y: bounds.minY + CGFloat(frame.y)),
                      proposal: ProposedViewSize(width: CGFloat(frame.width), height: CGFloat(frame.height)))
        }
    }
}

/// The tag on example content in the first-run screens (Nights, Spots, Feed), so an
/// example never reads as a real night or a real spot.
struct ExampleTag: View {
    var body: some View {
        Text(FirstRunExamples.label)
            .font(Theme.caption).fontWeight(.semibold)
            .foregroundColor(Theme.textSecondary)
            // One short word: never wrapped or hyphenated ("Exam-ple"); it scales down a little
            // before it would have to.
            .lineLimit(1).minimumScaleFactor(0.8).fixedSize()
            .padding(.horizontal, Theme.spaceSM).padding(.vertical, Theme.spaceXS)
            // `background` with a hairline, not a `border` fill: keeps the label at AA contrast.
            .background(Theme.background)
            .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
            .clipShape(Capsule())
            .accessibilityLabel(FirstRunExamples.label)
    }
}

/// The accessibility label for an `AppTextField`: the explicit label when it has one, else the placeholder.
func appTextFieldAccessibilityLabel(label: String?, placeholder: String) -> String {
    let trimmed = label?.trimmingCharacters(in: .whitespaces) ?? ""
    return trimmed.isEmpty ? placeholder : trimmed
}

/// The body font for a text field at `size`. A TextField's text is drawn by UIKit, which sizes
/// `.body` from the window's text size rather than SwiftUI's `dynamicTypeSize`, so typed text
/// could stay at the standard size while the screen around it grew. A UIFont built for the
/// environment's size always matches. Same approach as `Theme.fieldBody` in #143; switch to that
/// once it merges.
func appFieldBody(at size: DynamicTypeSize) -> Font {
    Font(UIFont.preferredFont(forTextStyle: .body,
                              compatibleWith: UITraitCollection(preferredContentSizeCategory:
                                                                    appContentSizeCategory(size))))
}

/// UIKit's name for a Dynamic Type size.
func appContentSizeCategory(_ size: DynamicTypeSize) -> UIContentSizeCategory {
    switch size {
    case .xSmall: return .extraSmall
    case .small: return .small
    case .medium: return .medium
    case .large: return .large
    case .xLarge: return .extraLarge
    case .xxLarge: return .extraExtraLarge
    case .xxxLarge: return .extraExtraExtraLarge
    case .accessibility1: return .accessibilityMedium
    case .accessibility2: return .accessibilityLarge
    case .accessibility3: return .accessibilityExtraLarge
    case .accessibility4: return .accessibilityExtraExtraLarge
    case .accessibility5: return .accessibilityExtraExtraExtraLarge
    @unknown default: return .large
    }
}
