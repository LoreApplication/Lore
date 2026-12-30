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
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The least room at each side of the number at standard text sizes.
    static let standardSidePadding: CGFloat = 6
    var body: some View {
        pill.accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        guard let score else { return "Not scored yet" }
        return hidden ? band.label : "Score \(String(format: "%.1f", score)), \(band.label)"
    }

    /// The words or number on the pill: the band label while hidden, else the score.
    static func text(score: Double?, band: Band, hidden: Bool) -> String {
        guard let score else { return "—" }
        return hidden ? band.label : String(format: "%.1f", score)
    }

    @ViewBuilder private var pill: some View {
        if hidden {
            Text(Self.text(score: score, band: band, hidden: true))
                .font(Theme.caption).fontWeight(.semibold)
                .foregroundColor(band.color)
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(minWidth: small ? 40 : 50, minHeight: small ? 24 : 32)
                .background(band.color.opacity(0.08))
                .cornerRadius(Theme.radiusMD)
        } else {
            Text(Self.text(score: score, band: band, hidden: false))
                .font(Theme.score)
                .foregroundColor(band.color)
                // At accessibility sizes the number is wider than the minimum, so it needs its own
                // room at the sides. At standard size "10.0" is too: with no padding it filled the
                // pill edge to edge. Short scores still get the 50pt minimum.
                .padding(.horizontal, typeSize.isAccessibilitySize ? Theme.spaceSM : Self.standardSidePadding)
                .frame(minWidth: small ? 40 : 50)
                .padding(.vertical, small ? 3 : 6)
                .background(band.color.opacity(0.08))
                .cornerRadius(Theme.radiusMD)
        }
    }
}

/// The round background behind a small icon button on a card. It grows at accessibility text
/// sizes, so the circle never cuts the icon off.
private struct RoundGlyph: ViewModifier {
    let filled: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var side: CGFloat {
        guard filled, typeSize.isAccessibilitySize else { return 30 }
        return typeSize >= .accessibility4 ? 66 : 56
    }

    func body(content: Content) -> some View {
        content
            .frame(width: side, height: side)
            .background(filled ? Theme.background : Color.clear, in: Circle())
    }
}

extension View {
    func roundGlyph(filled: Bool = true) -> some View { modifier(RoundGlyph(filled: filled)) }
}

/// What a `ScorePill` is given, worked out apart from the view so tests can read it.
struct ScorePillContent {
    let score: Double?
    let band: Band
    let hidden: Bool

    /// The words or number the pill shows.
    var text: String { ScorePill.text(score: score, band: band, hidden: hidden) }

    /// A night card's pill. While hidden, a night with no bucket (old, unranked) shows "—",
    /// not a label.
    static func night(score: Double?, bucket: Bucket?, scoresVisible: Bool) -> ScorePillContent {
        ScorePillContent(score: (scoresVisible || bucket != nil) ? score : nil,
                         band: displayBand(bucket: bucket, score: score, scoresVisible: scoresVisible),
                         hidden: !scoresVisible)
    }

    /// A stop's pill (Spots rows, a spot's visits).
    static func stop(score: Double?, bucket: Bucket?, scoresVisible: Bool) -> ScorePillContent {
        ScorePillContent(score: score,
                         band: displayBand(bucket: bucket, score: score, scoresVisible: scoresVisible),
                         hidden: !scoresVisible)
    }
}

extension ScorePill {
    init(_ content: ScorePillContent, small: Bool = false) {
        self.init(score: content.score, band: content.band, small: small, hidden: content.hidden)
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
        // The facelift: a highlighted chip is ink on the pastel gradient, the others a `fill` chip.
        HStack(spacing: Theme.spaceXS) {
            Image(systemName: icon).font(Theme.caption)
                .foregroundColor(highlight ? Facelift.Colors.ink : Theme.textSecondary)
            Text(name).font(Theme.caption)
                .fixedSize(horizontal: false, vertical: true)
            if highlight {
                Image(systemName: "star.fill").font(Theme.caption).foregroundColor(Facelift.Colors.ink)
            }
        }
        .foregroundColor(highlight ? Facelift.Colors.ink : Theme.text)
        .padding(.horizontal, Theme.spaceSM).padding(.vertical, 3)
        .background { FaceliftAccentGround(shape: RoundedRectangle(cornerRadius: 14), on: highlight,
                                           off: Facelift.Colors.fill) }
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
    /// Shows a spinner before the title, for a request on its way ("Sending…").
    var busy: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spaceSM) {
                if busy {
                    ProgressView().progressViewStyle(RouteProgressStyle(inTint: true))
                        .tint(disabled ? Theme.textSecondary : Facelift.Colors.ink)
                }
                Text(title)
            }
            .font(Theme.body).fontWeight(.semibold)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            // The facelift's one accent: ink on the pastel gradient pill (was white on crimson).
            .background { FaceliftAccentGround(shape: Capsule(), on: !disabled, off: Theme.border) }
            .foregroundColor(disabled ? Theme.textSecondary : Facelift.Colors.ink)
            .contentShape(Capsule())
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
    /// long address is never cut with "…", and it wraps without hyphens (see `HyphenFreeTextView`).
    var singleLine: Bool = false
    /// What VoiceOver calls the field (and what a screenshot page can caption it with).
    /// Defaults to the placeholder.
    var label: String? = nil
    /// Keyboard, capitals, autocorrect, Return key and content type for a `singleLine` field. Set
    /// them here, not with `.keyboardType` / `.textInputAutocapitalization` /
    /// `.autocorrectionDisabled` / `.submitLabel` / `.textContentType` on the field: at
    /// accessibility sizes a `singleLine` field is a UIKit text view, which those SwiftUI
    /// modifiers don't reach. Nil leaves the caller's own modifiers.
    var input: AppFieldInput? = nil
    @FocusState private var focused: Bool
    /// Bumped to put the cursor in the UIKit text view (see `HyphenFreeTextView.focusRequest`).
    @State private var focusRequest = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Whether typed text wraps onto more lines: always for `wraps`, and for `singleLine` fields
    /// at accessibility sizes only, where one line can't show a whole email ("maya.f@email.co…").
    /// Standard sizes keep the one-line field as before.
    static func typedTextWraps(wraps: Bool, singleLine: Bool, at size: DynamicTypeSize) -> Bool {
        wraps || (singleLine && size.isAccessibilitySize)
    }
    /// Whether the field is drawn by `HyphenFreeTextView` instead of a SwiftUI TextField: a
    /// `singleLine` field that wraps. A wrapping SwiftUI TextField hyphenates where it breaks a
    /// line ("maya.f@email.-" / "com"), and SwiftUI has no setting to stop it on iOS 17.
    static func usesHyphenFreeView(wraps: Bool, singleLine: Bool, at size: DynamicTypeSize) -> Bool {
        singleLine && !wraps && typedTextWraps(wraps: wraps, singleLine: singleLine, at: size)
    }
    var body: some View {
        let multiline = AppTextField.typedTextWraps(wraps: wraps, singleLine: singleLine, at: typeSize)
        let hyphenFree = AppTextField.usesHyphenFreeView(wraps: wraps, singleLine: singleLine, at: typeSize)
        Group {
            if hyphenFree {
                // Up to six lines: an email can need more than three at AX5 (about 12 characters
                // a line), and past the limit the view scrolls inside. Return never adds a line:
                // it dismisses the keyboard.
                HyphenFreeTextView(text: $text, font: appFieldUIFont(at: typeSize),
                                   textColor: UIColor(Theme.text), tint: UIColor(Theme.accent),
                                   input: input ?? AppFieldInput(), maxLines: 6,
                                   accessibilityLabel: appTextFieldAccessibilityLabel(label: label, placeholder: placeholder),
                                   focusRequest: focusRequest)
            } else {
                // The visible placeholder is drawn below; VoiceOver reads `label`, else the placeholder.
                TextField(placeholder, text: $text, prompt: Text(""), axis: multiline ? .vertical : .horizontal)
                    .lineLimit(!multiline ? 1...1 : (wraps ? 1...3 : 1...6))
                    // A vertical-axis field takes Return as a newline. This is still a one-line
                    // value, so Return reads "Done" and dismisses the keyboard instead.
                    .modifier(ReturnDismisses(enabled: wraps) { focused = false })
                    .modifier(AppFieldInputTraits(input: input))
                    .focused($focused)
            }
        }
        .accessibilityLabel(appTextFieldAccessibilityLabel(label: label, placeholder: placeholder))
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
            if hyphenFree { focusRequest += 1 } else { focused = true }
        })
        .modifier(AppFieldBox())
    }
}

/// The box every one-value field is drawn in: `AppTextField` and the password fields. Typed text
/// and placeholder follow the screen's text size (see `Theme.fieldBody`), on `surface`, inside a
/// `fieldBorder` outline. Before round 11 the password fields drew their own box with the lighter
/// `border` outline and `Theme.body`, so they didn't match the email field above them.
struct AppFieldBox: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The outline colour.
    static let border = Theme.fieldBorder

    func body(content: Content) -> some View {
        content
            .font(Theme.fieldBody(at: typeSize))
            .foregroundColor(Theme.text)
            .tint(Theme.accent)
            .padding(Theme.spaceMD)
            .background(Theme.surface)
            .cornerRadius(Theme.radiusMD)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(AppFieldBox.border, lineWidth: 1))
    }
}

/// How a one-value field types: keyboard, capitals, autocorrect and the Return key's label.
struct AppFieldInput: Equatable {
    var keyboard: UIKeyboardType = .default
    /// `.sentences` is the system default; `.none` is SwiftUI's `.never`.
    var capitals: UITextAutocapitalizationType = .sentences
    var autocorrects: Bool = true
    /// Return reads "Done" (SwiftUI's `.submitLabel(.done)`); otherwise the system's "return".
    var doneKey: Bool = false
    /// What the field holds, for Password AutoFill and QuickType (`UITextInputTraits.textContentType`):
    /// `.username` marks the field AutoFill fills with a saved login's user name. Nil sets nothing.
    var contentType: UITextContentType? = nil

    static let email = AppFieldInput(keyboard: .emailAddress, capitals: .none, autocorrects: false)
    static let username = AppFieldInput(capitals: .none, autocorrects: false)
    static let phone = AppFieldInput(keyboard: .phonePad)

    /// The same, with a "Done" Return key.
    var withDoneKey: AppFieldInput {
        var input = self
        input.doneKey = true
        return input
    }

    /// The same, with `contentType` set.
    func withContentType(_ type: UITextContentType) -> AppFieldInput {
        var input = self
        input.contentType = type
        return input
    }
}

/// Applies an `AppFieldInput` to a SwiftUI TextField. Nil applies nothing, so a caller's own
/// `.keyboardType` and the like still reach the field.
private struct AppFieldInputTraits: ViewModifier {
    let input: AppFieldInput?
    @ViewBuilder func body(content: Content) -> some View {
        if let input {
            content
                .keyboardType(input.keyboard)
                .textInputAutocapitalization(input.capitals.swiftUI)
                .autocorrectionDisabled(!input.autocorrects)
                .modifier(DoneKey(enabled: input.doneKey))
                .modifier(ContentType(type: input.contentType))
        } else {
            content
        }
    }
    private struct DoneKey: ViewModifier {
        let enabled: Bool
        @ViewBuilder func body(content: Content) -> some View {
            if enabled { content.submitLabel(.done) } else { content }
        }
    }
    /// Only when set, so a caller's own `.textContentType` isn't cleared.
    private struct ContentType: ViewModifier {
        let type: UITextContentType?
        @ViewBuilder func body(content: Content) -> some View {
            if let type { content.textContentType(type) } else { content }
        }
    }
}

private extension UITextAutocapitalizationType {
    var swiftUI: TextInputAutocapitalization {
        switch self {
        case .none: return .never
        case .words: return .words
        case .allCharacters: return .characters
        default: return .sentences
        }
    }
}

/// A one-value field's typed text as a UIKit text view that wraps without hyphens, for
/// `singleLine` fields at accessibility sizes. A wrapping SwiftUI TextField (vertical axis) breaks
/// "maya.f@email.com" as "maya.f@email.-" / "com", showing a hyphen that isn't in the address, and
/// on iOS 17 SwiftUI has no environment or typesetting setting to turn that off. Here every line
/// is laid out with `paragraphStyle`: character wrapping (a line breaks after whatever character
/// fills it, and hyphenation only ever happens in word wrapping), hyphenation factor 0 and
/// no language-default hyphenation, set on the text and on what's typed next.
/// Where each line ends is chosen by `AddressLineBreaks` (after "@" or ".", never one letter
/// alone): character wrapping alone gave "maya.f@email.co" / "m" in round 11. The view is
/// TextKit 1 so that `AddressLineBreakContainer` can size each line to end there (see it for why).
/// Return never adds a line: it dismisses the keyboard. Pasted line breaks are flattened.
struct HyphenFreeTextView: UIViewRepresentable {
    @Binding var text: String
    let font: UIFont
    let textColor: UIColor
    let tint: UIColor
    let input: AppFieldInput
    /// Lines shown before the view scrolls inside.
    let maxLines: Int
    /// What VoiceOver calls the field (the SwiftUI label is set on it too).
    var accessibilityLabel: String? = nil
    /// Changing this puts the cursor in the view (the placeholder's tap action).
    var focusRequest: Int = 0

    /// No hyphens, ever: wrap at characters, hyphenation off, and no per-language default.
    static let paragraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byCharWrapping
        style.hyphenationFactor = 0
        style.usesDefaultHyphenation = false
        return style
    }()

    static func attributes(font: UIFont, color: UIColor) -> [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: color, .paragraphStyle: paragraphStyle]
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> UITextView {
        let view = Self.makeTextView()
        view.delegate = context.coordinator
        context.coordinator.focusRequest = focusRequest
        configure(view, isEnabled: context.environment.isEnabled, coordinator: context.coordinator)
        return view
    }

    /// The text view, on a TextKit 1 stack whose container is an `AddressLineBreakContainer`.
    /// A plain `UITextView()` is TextKit 2 on iOS 16 and later, which has no per-line hook to end
    /// a line at a chosen character. TextKit 1 is fully supported on iOS 17, and this view uses
    /// nothing TextKit 2 adds (it holds one short line of Latin text, typically an email).
    static func makeTextView() -> UITextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = AddressLineBreakContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let view = TextKit1TextView(frame: .zero, textContainer: container, storage: storage)
        view.backgroundColor = .clear
        // Laid out like a SwiftUI TextField: no inset, text from the leading edge.
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.lineBreakMode = .byCharWrapping
        view.isScrollEnabled = false
        view.adjustsFontForContentSizeCategory = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    /// A text view that keeps its own TextKit 1 text storage alive (the layout manager and the
    /// container only point at it weakly).
    final class TextKit1TextView: UITextView {
        private let storage: NSTextStorage
        init(frame: CGRect, textContainer: NSTextContainer, storage: NSTextStorage) {
            self.storage = storage
            super.init(frame: frame, textContainer: textContainer)
        }
        required init?(coder: NSCoder) { nil }
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.text = $text
        configure(view, isEnabled: context.environment.isEnabled, coordinator: context.coordinator)
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            DispatchQueue.main.async { view.becomeFirstResponder() }
        }
    }

    /// Sets the view's typing traits, look and text, always with `paragraphStyle`. The text is
    /// only replaced when it or the font changed, so typing, undo and autocorrect aren't reset on
    /// every keystroke.
    func configure(_ view: UITextView, isEnabled: Bool, coordinator: Coordinator) {
        view.keyboardType = input.keyboard
        view.autocapitalizationType = input.capitals
        view.autocorrectionType = input.autocorrects ? .default : .no
        view.returnKeyType = input.doneKey ? .done : .default
        // Password AutoFill supports UITextView as well as UITextField once it is tagged: without
        // this the XL email field wasn't the login's user name field (BB-43).
        view.textContentType = input.contentType
        view.tintColor = tint
        view.isEditable = isEnabled
        view.isSelectable = isEnabled
        view.accessibilityLabel = accessibilityLabel
        let attributes = Self.attributes(font: font, color: textColor)
        let fontChanged = coordinator.appliedFont.map {
            $0.fontName != font.fontName || $0.pointSize != font.pointSize
        } ?? true
        if view.text != text || fontChanged {
            view.attributedText = NSAttributedString(string: text, attributes: attributes)
            // An empty view sizes its one line from `font`, not from typing attributes.
            view.font = font
            view.textColor = textColor
            let end = (text as NSString).length
            view.selectedRange = NSRange(location: end, length: 0)
            coordinator.appliedFont = font
        }
        view.typingAttributes = attributes
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        var width = proposal.width ?? uiView.sizeThatFits(unbounded).width
        if !width.isFinite { width = uiView.sizeThatFits(unbounded).width }
        let fitting = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let lineHeight = ceil(font.lineHeight)
        let maxHeight = ceil(font.lineHeight * CGFloat(maxLines))
        // Past `maxLines` the view keeps its height and scrolls inside, like a line-limited field.
        uiView.isScrollEnabled = fitting > maxHeight + 0.5
        return CGSize(width: width, height: max(lineHeight, min(fitting, maxHeight)))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        var focusRequest = 0
        /// The font the view's text was last set in.
        var appliedFont: UIFont?
        init(text: Binding<String>) { self.text = text }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange,
                      replacementText replacement: String) -> Bool {
            // Return (on-screen or hardware) dismisses the keyboard and adds nothing.
            if replacement.count == 1, replacement.first?.isNewline == true {
                textView.resignFirstResponder()
                return false
            }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            var value = textView.text ?? ""
            if value.contains(where: \.isNewline) {
                // Pasted line breaks: flatten onto one line, as the SwiftUI field does.
                value = singleLineText(value)
                var attributes = textView.typingAttributes
                attributes[.paragraphStyle] = HyphenFreeTextView.paragraphStyle
                textView.attributedText = NSAttributedString(string: value, attributes: attributes)
                textView.typingAttributes = attributes
            } else if textView.markedTextRange == nil, textView.textStorage.length > 0 {
                // Keep every character on the no-hyphen style, whatever was pasted or typed.
                textView.textStorage.addAttribute(.paragraphStyle, value: HyphenFreeTextView.paragraphStyle,
                                                  range: NSRange(location: 0, length: textView.textStorage.length))
            }
            // A keystroke can move an earlier line's end (typing the "@" makes it the break), so
            // lay every line out again. The value is one short line, so this is cheap.
            if textView.textLayoutManager == nil, textView.textStorage.length > 0 {
                textView.layoutManager.invalidateLayout(
                    forCharacterRange: NSRange(location: 0, length: textView.textStorage.length),
                    actualCharacterRange: nil)
            }
            if text.wrappedValue != value { text.wrappedValue = value }
        }
    }
}

/// A TextKit 1 text container that ends each line where `AddressLineBreaks` says: after "@" or
/// "." in an email, never one letter alone. It does this by narrowing each line's rect to the
/// width of the text that line should hold, plus half the next character, so character wrapping
/// stops exactly there. Nothing is added to the text.
///
/// Why not a layout manager delegate: `layoutManager(_:shouldBreakLineByWordBeforeCharacterAt:)`
/// can only turn down break points the system already offers, and Unicode line breaking offers
/// none inside "maya.f@email.com" ("." before a letter never breaks), so word wrapping falls
/// back to character breaks anyway.
final class AddressLineBreakContainer: NSTextContainer {
    override var isSimpleRectangularTextContainer: Bool { false }

    override func lineFragmentRect(forProposedRect proposedRect: CGRect, at characterIndex: Int,
                                   writingDirection baseWritingDirection: NSWritingDirection,
                                   remaining remainingRect: UnsafeMutablePointer<CGRect>?) -> CGRect {
        var rect = super.lineFragmentRect(forProposedRect: proposedRect, at: characterIndex,
                                          writingDirection: baseWritingDirection, remaining: remainingRect)
        guard let storage = layoutManager?.textStorage, characterIndex < storage.length else { return rect }
        let padding = 2 * lineFragmentPadding
        if let width = Self.lineWidth(in: storage, from: characterIndex, available: rect.width - padding) {
            rect.size.width = min(rect.width, width + padding)
        }
        return rect
    }

    /// The width a line starting at UTF-16 offset `start` should get so that it ends where
    /// `AddressLineBreaks` chooses, or nil to leave the line its full width (it's the last line,
    /// or `start` isn't the start of a character).
    static func lineWidth(in text: NSAttributedString, from start: Int, available: CGFloat) -> CGFloat? {
        // The text as characters, with each one's UTF-16 range.
        var ranges: [NSRange] = []
        var chars: [Character] = []
        let string = text.string as NSString
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length),
                                   options: .byComposedCharacterSequences) { sub, range, _, _ in
            ranges.append(range)
            chars.append(sub.flatMap(\.first) ?? " ")
        }
        guard let first = ranges.firstIndex(where: { $0.location == start }) else { return nil }
        func utf16(_ r: Range<Int>) -> NSRange {
            NSRange(location: ranges[r.lowerBound].location,
                    length: NSMaxRange(ranges[r.upperBound - 1]) - ranges[r.lowerBound].location)
        }
        func width(_ r: Range<Int>) -> CGFloat { ceil(text.attributedSubstring(from: utf16(r)).size().width) }
        // A hair under the full width, so a line measured on its own as just fitting still fits
        // when laid out in place.
        let end = AddressLineBreaks.lineEnd(chars, from: first) { width($0) <= available - 1 }
        guard end < chars.count else { return nil }
        return width(first..<end) + width(end..<(end + 1)) / 2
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
    /// Not iOS's placeholder grey: it was too faint to read on the fields, worst in dark mode.
    var color: Color = Theme.textSecondary
    var onTap: () -> Void = {}
    func body(content: Content) -> some View {
        ZStack(alignment: .topLeading) {
            if isShown {
                Text(text)
                    .foregroundColor(color)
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

/// The Lore wordmark: "lore." as drawn on the app icon. A vector template image
/// (`LoreWordmark` in Assets.xcassets), so it takes `Theme.text` in light and dark mode. It
/// replaces the "Lore" title that was set in `Theme.display` on the header and on login.
struct LoreWordmark: View {
    /// How big it's drawn: the header's mark, or the Feed's title (the facelift's "lore." in place
    /// of the word "Feed").
    enum Size: Equatable {
        case header, feedTitle

        /// Height at the default text size.
        var baseHeight: CGFloat { self == .header ? LoreWordmark.baseHeight : LoreWordmark.feedTitleBaseHeight }
        /// The most it grows with large text sizes.
        var maxHeight: CGFloat { self == .header ? LoreWordmark.maxHeight : LoreWordmark.feedTitleMaxHeight }
        /// The drawn height for `scaled`, the base height scaled for the text size.
        func height(scaled: CGFloat) -> CGFloat { min(scaled, maxHeight) }
    }

    /// The asset's name.
    static let imageName = "LoreWordmark"
    /// What VoiceOver reads.
    static let accessibilityLabel = "Lore"
    /// Height at the default text size. The "l" then stands about as tall as a capital in
    /// `Theme.display` (34 pt), so the mark sits where the old title did.
    static let baseHeight: CGFloat = 26
    /// The most it grows with large text sizes: it's a logo, not text to read.
    static let maxHeight: CGFloat = 36
    /// The Feed's title: 44 pt at the default size (`FeedHeaderSpec`; the mockup's was 58), growing
    /// a little at most.
    static let feedTitleBaseHeight = CGFloat(FeedHeaderSpec.wordmark)
    static let feedTitleMaxHeight = CGFloat(FeedHeaderSpec.wordmarkMax)

    /// The drawn height for `scaled`, the base height scaled for the text size.
    static func height(scaled: CGFloat) -> CGFloat { min(scaled, maxHeight) }

    /// Marks it as the screen's heading, as the "Lore" title was.
    let isHeader: Bool
    let size: Size
    /// Each size's base height, scaled for the text size. (Each scales its own base: a metric of 1
    /// doesn't grow, because SwiftUI rounds the scaled value.)
    @ScaledMetric(relativeTo: .largeTitle) private var headerHeight: CGFloat = LoreWordmark.baseHeight
    @ScaledMetric(relativeTo: .largeTitle) private var feedTitleHeight: CGFloat = LoreWordmark.feedTitleBaseHeight
    @Environment(\.newYears) private var newYears

    /// The Feed's title warms to gold on December 31 and January 1 (`NewYearsLook`).
    private var ink: AnyShapeStyle {
        size == .feedTitle && newYears != nil ? AnyShapeStyle(NewYearsStyle.wordmark) : AnyShapeStyle(Theme.text)
    }

    init(isHeader: Bool = false, size: Size = .header) {
        self.isHeader = isHeader
        self.size = size
    }

    var body: some View {
        Image(Self.imageName)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(height: size.height(scaled: size == .header ? headerHeight : feedTitleHeight))
            .foregroundStyle(ink)
            .accessibilityLabel(Text(Self.accessibilityLabel))
            // Read as the name it is ("Lore, heading"), not as a picture.
            .accessibilityRemoveTraits(.isImage)
            .accessibilityAddTraits(isHeader ? .isHeader : [])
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
    /// The colour of a segment not reached yet. `border` by default; a tinted card passes a
    /// stronger one, since `border` all but disappears on `accentWash` in dark mode.
    var emptyColor: Color = Theme.border
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<total, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3)
                    .fill(i < done ? Theme.accent : emptyColor)
                    .frame(height: 3.5)
            }
        }
    }
}

/// The back arrow or X in a step header. Its circle has a fixed size, so the icon stops growing
/// with the text size before it spills out of the circle.
struct StepHeaderIcon: View {
    let systemName: String
    var body: some View {
        Image(systemName: systemName).dynamicTypeSize(...DynamicTypeSize.xLarge)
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
                        StepHeaderIcon(systemName: "arrow.left").foregroundColor(Theme.text)
                            .frame(width: 34, height: 34).background(Theme.surface).clipShape(Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Back")
                } else { Spacer().frame(width: 44) }
                Spacer()
                if let onClose = onClose {
                    Button(action: onClose) {
                        StepHeaderIcon(systemName: "xmark").foregroundColor(Theme.textSecondary)
                            .frame(width: 34, height: 34).background(Theme.surface).clipShape(Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    // The circle, not its wider tap area, ends on the content's right edge.
                    .padding(.trailing, -5)
                    .accessibilityLabel("Close")
                }
            }
            .padding(.bottom, 6)
            Text(title)
                .font(Theme.display)
                .foregroundColor(Theme.text)
                .accessibilityAddTraits(.isHeader)
            if let sub = sub {
                Group {
                    // "Stop 1 of 3 · Dinner" wraps between its parts, never leaving a dot at a line's end.
                    if sub.contains(" · ") { ChoiceCardView.MetaLine(line: sub) } else { Text(sub) }
                }
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
        .padding(.bottom, 14)
    }
}

extension View {
    /// At least 44 x 44pt (Apple's minimum tap target) at every text size, with the whole frame
    /// taking the tap, not just the glyphs. For text-only buttons. `alignment` places a short
    /// label inside the wider frame (`.trailing` keeps it on a card's trailing edge).
    func minTapTarget(alignment: Alignment = .center) -> some View {
        frame(minWidth: 44, minHeight: 44, alignment: alignment).contentShape(Rectangle())
    }
}

/// An accent text link: "Find a friend", "You were there. Rank it too →", "Compare with friends".
/// Its tap area is at least 44pt tall (`minTapTarget`); the text wraps at large sizes.
struct TextLinkButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // The arrow stays with the last word when the link wraps, and the lines start together.
            Text(title.replacingOccurrences(of: " →", with: "\u{00A0}→"))
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                .multilineTextAlignment(.leading)
                .minTapTarget()
        }
        .accessibilityLabel(title)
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

/// The stack a list of night cards sits in, on a page that scrolls: a plain stack for a short list,
/// a lazy one for a long history (`NightsTab.buildsWholeList`). Both are as wide as the page.
///
/// For the lazy one, give every `ForEach` element exactly one view: a row that is sometimes one
/// view and sometimes two changes the stack's count and length as it is built and dropped.
struct NightListStack<Content: View>: View {
    /// Every night in the list, whatever filter is on.
    let count: Int
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        if NightsTab.buildsWholeList(count: count) {
            VStack(alignment: .leading, spacing: spacing, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            LazyVStack(alignment: .leading, spacing: spacing, content: content)
        }
    }
}

/// The width a wrapping flow (ChoiceCardView.MetaFlow, SpotRow.MetaFlow,
/// ItineraryLine.RouteFlow and the morning debrief's RouteFlow) lays its parts out for when it
/// places them or reports their baselines.
///
/// sizeThatFits lays out for the proposed width. The bounds a parent then gives the flow can be
/// narrower: a parent that hugs its child hands it the width of its widest row, which is less
/// than the proposal whenever the content doesn't fill the proposal. Laying out again for that
/// narrower width can wrap a part or segment that fit at the proposed width, so the placed rows
/// are taller than the height sizeThatFits reported and run over what is below. Using the
/// proposal's width here lays the parts out exactly as sizeThatFits did. (This was not the Pro
/// Max profile freeze, which outlived it: see `NightListStack`.) With no finite proposal (an
/// ideal-size query), the bounds are the width.
func flowLayoutWidth(proposal: ProposedViewSize, bounds: CGRect) -> CGFloat {
    if let width = proposal.width, width.isFinite { return width }
    return bounds.width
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

// MARK: - Layout spruce-ups (LoreCore's LayoutSpruce.swift)

/// A screen's big lowercase title ("lists", "activity") in the facelift's Gelasio semibold
/// italic. It grows with Dynamic Type up to `SpruceTitle.maxSize`, then scales down to fit
/// rather than break or truncate the word. VoiceOver reads the screen's name as before, as a
/// heading. Feed's title is the lore. wordmark, not this.
struct SpruceScreenTitle: View {
    let title: String
    @ScaledMetric(relativeTo: .largeTitle) private var scaled: CGFloat = CGFloat(SpruceTitle.baseSize)

    /// The size the title draws at for a Dynamic Type `scaled` size.
    static func pointSize(scaled: CGFloat) -> CGFloat {
        CGFloat(SpruceTitle.pointSize(scaled: Double(scaled)))
    }

    /// Gelasio semibold italic at a fixed `size` (it's already scaled), or the system serif
    /// italic if the font isn't in the bundle.
    static func font(size: CGFloat) -> Font {
        let name = Facelift.FontName.serifSemiBoldItalic
        guard Facelift.FontName.isAvailable(name) else {
            return Font.system(size: size, weight: .semibold, design: .serif).italic()
        }
        return Font.custom(name, fixedSize: size)
    }

    var body: some View {
        let size = Self.pointSize(scaled: scaled)
        Text(SpruceTitle.text(title))
            .font(Self.font(size: size))
            .foregroundColor(Theme.text)
            .lineLimit(1)
            .minimumScaleFactor(CGFloat(SpruceTitle.minimumScale))
            // The italic's last letter leans past its advance; this keeps it from being clipped.
            .padding(.trailing, size * 0.06)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// A night card's ground: one rounded card with a 1 pt hairline (the accent, 2 pt, on a
    /// night just logged). Light grey on the white page, warm card on dark paper.
    func spruceNightCard(fresh: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(SpruceCard.radius), style: .continuous)
        // The facelift: the card's edge is the 1 pt glass hairline; a night just logged gets
        // the pastel gradient, 2 pt.
        return background(Theme.surface)
            .clipShape(shape)
            .overlay {
                if fresh {
                    shape.strokeBorder(Facelift.Gradients.pastel, lineWidth: 2)
                } else {
                    shape.strokeBorder(Facelift.Colors.glassLine, lineWidth: 1)
                }
            }
    }

    /// Lets a night card in a container padded `containerEdge` from the screen's edge reach to
    /// `SpruceCard.screenEdge` (6 pt) from it.
    func spruceCardBleed(containerEdge: CGFloat = Theme.pageEdge) -> some View {
        padding(.horizontal, -CGFloat(SpruceCard.bleed(containerEdge: Double(containerEdge))))
    }
}

/// The accessibility label for an `AppTextField`: the explicit label when it has one, else the placeholder.
func appTextFieldAccessibilityLabel(label: String?, placeholder: String) -> String {
    let trimmed = label?.trimmingCharacters(in: .whitespaces) ?? ""
    return trimmed.isEmpty ? placeholder : trimmed
}

/// `Theme.fieldBody` as a UIFont, for the UIKit text view a `singleLine` field uses at XL.
func appFieldUIFont(at size: DynamicTypeSize) -> UIFont {
    UIFont.preferredFont(forTextStyle: .body,
                         compatibleWith: UITraitCollection(preferredContentSizeCategory:
                                                               Theme.contentSizeCategory(size)))
}

// MARK: - A question before something is removed

extension View {
    /// Asks a question in a sheet that shows all of its text: a title, what will happen, the action
    /// and Cancel. For a question too long for `confirmationDialog`: iOS 26 draws that as a narrow
    /// bubble with no Cancel button, and at the largest text sizes it cuts the message off.
    /// `onConfirm` runs once the sheet has closed, so it can show an alert or close the screen.
    /// `onCancel` runs once it has closed any other way: Cancel, or a swipe down.
    func question(_ title: String, message: String, action: String, isPresented: Binding<Bool>,
                  onConfirm: @escaping () -> Void, onCancel: (() -> Void)? = nil) -> some View {
        modifier(QuestionModifier(title: title, message: message, action: action,
                                  isPresented: isPresented, onConfirm: onConfirm, onCancel: onCancel))
    }
}

private struct QuestionModifier: ViewModifier {
    let title: String
    let message: String
    let action: String
    @Binding var isPresented: Bool
    let onConfirm: () -> Void
    var onCancel: (() -> Void)? = nil
    @State private var confirmed = false

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: {
            guard confirmed else { onCancel?(); return }
            confirmed = false
            onConfirm()
        }) {
            QuestionSheet(title: title, message: message, action: action,
                          onConfirm: { confirmed = true; isPresented = false },
                          onCancel: { isPresented = false })
        }
    }
}

/// The sheet `question` shows, as tall as its text. If that is taller than the phone it scrolls, with
/// a "More" bar under the text until the end (the buttons) is on screen.
struct QuestionSheet: View {
    let title: String
    let message: String
    let action: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var contentHeight: CGFloat = 300
    /// The bottom of the buttons, from the top of the sheet's area.
    @State private var contentEnd: CGFloat = 0
    /// The whole area, with the "More" bar. Without the bar's height, a bar shown while the sheet
    /// was still opening would keep the room it needs to go away.
    @State private var areaHeight: CGFloat = 0

    private static let space = "question"
    private static let endID = "question.end"
    /// Room for the drag handle, so scrolled text never runs under it.
    private static let handleSpace: CGFloat = 20

    /// True while some of the text or buttons is still below the edge.
    static func hasMore(contentEnd: CGFloat, areaHeight: CGFloat) -> Bool {
        areaHeight > 0 && contentEnd > areaHeight + 1
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                ScrollView {
                    page
                        .id(Self.endID)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
                        .onGeometryChange(for: CGFloat.self, of: { $0.frame(in: .named(Self.space)).maxY }) {
                            contentEnd = $0
                        }
                }
                .coordinateSpace(.named(Self.space))
                .scrollBounceBehavior(.basedOnSize)
                if Self.hasMore(contentEnd: contentEnd, areaHeight: areaHeight) {
                    moreBar { withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(Self.endID, anchor: .bottom) } }
                }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { areaHeight = $0 }
        }
        .padding(.top, Self.handleSpace)
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents([.height(contentHeight + Self.handleSpace)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.background)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            Text(title)
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            // `caption` is still large at accessibility sizes, and keeps more of the words on one
            // screen with the buttons.
            Text(message)
                .font(typeSize.isAccessibilitySize ? Theme.caption : Theme.body)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: Theme.spaceXS) {
                Button(action: onConfirm) {
                    Text(action)
                        .font(Theme.body).fontWeight(.semibold)
                        .foregroundColor(Theme.destructive)
                        .multilineTextAlignment(.center)
                        .padding(.vertical, Theme.spaceMD)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG)
                            .stroke(Theme.fieldBorder, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                Button(action: onCancel) {
                    Text("Cancel")
                        .font(Theme.body).fontWeight(.semibold)
                        .foregroundColor(Theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .padding(.top, Theme.spaceXS)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.top, Theme.spaceXS)
        .padding(.bottom, Theme.spaceSM)
    }

    /// Hidden from VoiceOver, which reads on past the edge by itself.
    private func moreBar(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.spaceSM) {
                Text("More")
                Image(systemName: "chevron.down")
            }
            .font(Theme.caption).fontWeight(.semibold)
            .foregroundColor(Theme.accent)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Theme.surface.ignoresSafeArea())
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .top)
        .accessibilityHidden(true)
    }
}
