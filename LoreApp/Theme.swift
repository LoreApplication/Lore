import SwiftUI
import UIKit

/// Warm paper and ink, one rose accent, three score colors.
/// Light and dark each resolve at render time.
enum Theme {
    // Page ground and the cards that sit on it.
    static let background = adaptive(0xF3EEE6, 0x12100E)
    static let surface = adaptive(0xFBF8F4, 0x1C1916)

    // Type.
    static let text = adaptive(0x1A1614, 0xF3EEE6)
    static let textSecondary = adaptive(0x6F675F, 0xA69C92)

    // Hairlines.
    static let border = adaptive(0xE3DBD1, 0x322C28)

    // The add button, links, and other actions. One hue.
    static let accent = adaptive(0xC23B56, 0xF2A8B4)
    static let onAccent = adaptive(0xFFF8F6, 0x1A1614)
    static let accentWash = adaptive(0xF8E6EA, 0x3C242A)

    // Loved / Fine / Meh. Not used for buttons or links.
    static let loved = adaptive(0x1F6B45, 0x8FCBAA)
    static let fine = adaptive(0x6E5220, 0xE2C48A)
    static let meh = adaptive(0x6E5A54, 0xCDB5AC)

    /// Dimmer over a photo. Stays dark in both modes because the photo does not flip.
    static let scrim = Color.black.opacity(0.45)
    static let onScrim = Color.white

    // Dynamic Type. Five sizes: 34, 28, 20, 17, 12 at the default content size.
    static let display = Font.system(.largeTitle, design: .serif, weight: .semibold)
    static let title = Font.system(.title3, design: .serif, weight: .semibold)
    static let body = Font.system(.body)
    static let caption = Font.system(.caption, weight: .medium)
    static let score = Font.system(.title, design: .serif, weight: .semibold)

    static let spaceXS: CGFloat = 4
    static let spaceSM: CGFloat = 8
    static let spaceMD: CGFloat = 12
    static let spaceLG: CGFloat = 16
    static let spaceXL: CGFloat = 24

    static let radiusSM: CGFloat = 8
    static let radiusMD: CGFloat = 12
    static let radiusLG: CGFloat = 16

    // Names the views still use. They point at the roles above.
    static var ink: Color { text }
    static var rose: Color { accent }
    static var wine: Color { accent }
    static var blush: Color { accentWash }
    static var paper: Color { background }
    static var cream: Color { surface }
    static var line: Color { border }
    static var muted: Color { textSecondary }
    static var amber: Color { fine }
    static var frameBg: Color { background }
}

extension Color {
    init(hex: String) {
        self.init(uiColor: UIColor(hex: hex))
    }
}

private func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(uiColor: UIColor { traits in
        UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
    })
}

private extension UIColor {
    convenience init(hex: UInt32) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255
        let g = CGFloat((hex >> 8) & 0xFF) / 255
        let b = CGFloat(hex & 0xFF) / 255
        self.init(red: r, green: g, blue: b, alpha: 1)
    }

    convenience init(hex: String) {
        var sanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        sanitized = sanitized.replacingOccurrences(of: "#", with: "")
        var rgb: UInt64 = 0
        Scanner(string: sanitized).scanHexInt64(&rgb)
        self.init(hex: UInt32(rgb))
    }
}
