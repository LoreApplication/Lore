import SwiftUI
import UIKit
import CoreText
import LoreCore

/// The letter in a face without a photo, in the middle of its circle. A font centers a letter by its
/// line and its advance, not by what's drawn: Glam's leaning capitals sat up to 3 pt low and to one side
/// in a 46 pt circle, each letter differently.
struct FaceLetter: View {
    let letter: String
    /// The name font you picked, on your own faces. Nil: the serif everyone else's use.
    var nameFont: NameFontChoice? = nil
    let size: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Text(letter)
            .font(nameFont.map { Facelift.Fonts.name($0, size: size, relativeTo: .title3) }
                  ?? Facelift.Fonts.serif(size, relativeTo: .title3))
            .offset(Self.nudge(letter, in: Self.uiFont(nameFont, size: size, typeSize: typeSize)))
    }

    /// The font `Text` draws it in, to measure.
    static func uiFont(_ choice: NameFontChoice?, size: CGFloat, typeSize: DynamicTypeSize) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let scaled = UIFontMetrics(forTextStyle: .title3)
            .scaledValue(for: size * CGFloat(choice?.sizeScale ?? 1), compatibleWith: traits)
        switch choice?.face {
        case .systemSans: return .systemFont(ofSize: scaled, weight: .semibold)
        case .bundled(let name): return UIFont(name: name, size: scaled) ?? .systemFont(ofSize: scaled)
        case nil: return UIFont(name: Facelift.FontName.serifSemiBoldItalic, size: scaled) ?? .systemFont(ofSize: scaled)
        }
    }

    /// From where the font puts the letter to the middle.
    static func nudge(_ letter: String, in font: UIFont) -> CGSize {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: letter, attributes: [.font: font]))
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        // Nothing with an outline (an emoji): the font's own centering.
        guard !ink.isNull, ink.width > 0, ink.height > 0 else { return .zero }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let advance = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        return CGSize(width: advance / 2 - ink.midX, height: ink.midY - (ascent - descent) / 2)
    }
}
