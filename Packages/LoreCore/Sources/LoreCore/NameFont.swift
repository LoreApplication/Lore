import Foundation

// Your name font: how your own name is drawn on your profile header ("Make it yours" in the
// first-run mockup, and the facelift note "your chosen name font on Profile"). Six choices, kept
// on this phone per account. Nothing goes to the server, and friends' profiles keep the default.

/// One of the six name fonts. The raw value is what's stored, so never rename a case's raw value.
public enum NameFontChoice: String, CaseIterable, Identifiable, Equatable {
    case classic, glam, clean, headline, scribble, loud

    /// Glam, the facelift's name font, for everyone who never picks one. Nothing changes for them.
    public static let standard: NameFontChoice = .glam

    public var id: String { rawValue }

    /// The choice's name in the picker.
    public var label: String {
        switch self {
        case .classic: return "Classic"
        case .glam: return "Glam"
        case .clean: return "Clean"
        case .headline: return "Headline"
        case .scribble: return "Scribble"
        case .loud: return "Loud"
        }
    }

    /// The face the app draws it in. Only fonts bundled with the app are named; the rest use the
    /// system's own (no handwritten font is bundled, so Scribble is the system rounded face).
    public var face: NameFontFace {
        switch self {
        case .classic: return .bundled(NameFontFace.gelasioItalic)
        case .glam: return .bundled(NameFontFace.playfairBoldItalic)
        case .clean: return .systemSans
        case .headline: return .bundled(NameFontFace.gelasioSemiBold)
        case .scribble: return .systemRounded
        case .loud: return .bundled(NameFontFace.syneExtraBold)
        }
    }

    /// How big the name is set, against Glam's size on the header (1). Syne is very wide and the
    /// system faces run larger than the serifs, so they're set a little smaller to fit a name the
    /// same way. The header still shrinks a long name to fit.
    public var sizeScale: Double {
        switch self {
        case .classic, .glam, .headline: return 1
        case .clean, .scribble: return 0.86
        case .loud: return 0.74
        }
    }

    /// Whether the face leans, so the header leaves room for the last letter.
    public var isItalic: Bool {
        switch self {
        case .classic, .glam: return true
        case .clean, .headline, .scribble, .loud: return false
        }
    }

    /// What's stored for `raw`, read back: an unknown or missing value is Glam.
    public static func decode(_ raw: String?) -> NameFontChoice {
        raw.flatMap(NameFontChoice.init(rawValue:)) ?? standard
    }
}

/// Where a name font comes from.
public enum NameFontFace: Equatable {
    /// A font bundled with the app, by PostScript name.
    case bundled(String)
    /// The system sans, semibold.
    case systemSans
    /// The system rounded design, semibold.
    case systemRounded

    public static let gelasioItalic = "Gelasio-Italic"
    public static let gelasioSemiBold = "Gelasio-SemiBold"
    public static let playfairBoldItalic = "PlayfairDisplay-BoldItalic"
    public static let syneExtraBold = "Syne-ExtraBold"
}

/// The picker's words, and the name it previews.
public enum NameFontCopy {
    /// The row in Edit profile and the picker's title.
    public static let title = "Name font"
    public static let subtitle = "How your name looks on your profile. Only on this phone."
    /// Shown when there's no name or username yet.
    public static let fallbackName = "Your name"

    /// The name each choice is drawn with: your display name, else your username, else "Your name".
    public static func previewName(displayName: String, username: String) -> String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        let handle = username.trimmingCharacters(in: .whitespacesAndNewlines)
        return handle.isEmpty ? fallbackName : handle
    }
}

/// The name font kept on this phone, per account.
public struct NameFontStore {
    public let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// The key for `userId` (lowercased, so the same account always finds its choice). Nil when
    /// nobody is signed in: then nothing is kept.
    public static func key(userId: String?) -> String? {
        guard let id = userId?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return "lore.nameFont.\(id.lowercased())"
    }

    /// The choice for `userId`, Glam when none was made.
    public func choice(userId: String?) -> NameFontChoice {
        NameFontChoice.decode(Self.key(userId: userId).flatMap { defaults.string(forKey: $0) })
    }

    /// Keeps `choice` for `userId`. Does nothing signed out.
    public func save(_ choice: NameFontChoice, userId: String?) {
        guard let key = Self.key(userId: userId) else { return }
        defaults.set(choice.rawValue, forKey: key)
    }
}
