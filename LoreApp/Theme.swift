import SwiftUI

enum Theme {
    static let ink    = Color(hex: "1C151A")
    static let rose    = Color(hex: "C2185B")
    static let wine    = Color(hex: "7A1F3D")
    static let blush    = Color(hex: "FBE7EE")
    static let paper    = Color(hex: "FCF8F5")
    static let cream    = Color.white
    static let line    = Color(hex: "EBDDE2")
    static let muted    = Color(hex: "8A7C82")
    static let amber    = Color(hex: "C98A2E")
    static let frameBg = Color(hex: "EFE6E9")

    static var serif: Font.Design { .serif }
}

extension Color {
    init(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")
        var rgb: UInt64 = 0
        Scanner(string: hexSanitized).scanHexInt64(&rgb)
        let r = Double((rgb & 0xFF0000) >> 16) / 255.0
        let g = Double((rgb & 0x00FF00) >> 8) / 255.0
        let b = Double(rgb & 0x0000FF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
