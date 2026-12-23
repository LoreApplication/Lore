import Foundation

// The Feed's top header and the profile's colored banner, in points at the standard text size
// (Ben's Dec 22 review: a header about 30% shorter, no app name on Profile, a more compact banner
// with Following and Edit profile inside it). The views read their spacing from here, so the
// proportions are tested. Line heights are the fonts' own at these sizes.

/// Feed's "lore." and "monday · dec 14", with the Activity bell.
public enum FeedHeaderSpec {
    /// The wordmark's height. Its width follows from the drawing, so it's never squeezed.
    public static let wordmark = 44.0
    /// The most it grows with large text: it's a logo, not text to read.
    public static let wordmarkMax = 50.0
    public static let kickerSize = 11.0
    public static let kickerGap = 0.0
    public static let top = 4.0
    public static let bottom = 5.0
    /// The bell's tap area (Apple HIG's smallest).
    public static let bell = 44.0

    /// The whole header at the standard text size.
    public static var height: Double {
        top + max(bell, wordmark + kickerGap + kickerSize * monoLine) + bottom
    }

    /// DM Mono's line height, as a multiple of its size.
    static let monoLine = 1.302
}

/// The profile's banner: photo, @handle, Share and Settings; your name; your stats; Following and
/// Edit profile.
public enum ProfileBannerSpec {
    /// The strip of page left between the status bar and the banner, where the app name was.
    public static let topStrip = 4.0
    /// Around the card. With `inner` the text lines up with the bio under it, 24 pt in.
    public static let outer = 8.0
    public static let inner = 16.0
    public static let radius = 32.0

    public static let top = 14.0
    public static let avatarRow = 48.0
    public static let nameGap = 2.0
    public static let nameSize = 40.0
    public static let statsGap = 10.0
    public static let buttonsGap = 10.0
    public static let bottom = 16.0

    /// The streak chip's padding. The vertical part reaches into the gaps around the stats, so
    /// the chip doesn't make the banner taller.
    public static let chipHorizontal = 10.0
    public static let chipVertical = 4.0

    /// Following and Edit profile: 36 pt to look at, 44 pt to tap.
    public static let button = 36.0
    public static let buttonTarget = 44.0
    public static let buttonGap = 8.0
    public static var buttonHitOutset: Double { (buttonTarget - button) / 2 }
    /// Their fill (white) and edge (ink), over the pastel. The same in light and dark mode,
    /// because the banner is.
    public static let buttonFillOpacity = 0.55
    public static let buttonEdgeOpacity = 0.18
    /// The stats' labels (ink) over the pastel: 4.5:1 on its deepest stop (0.62 was under 4:1).
    public static let labelOpacity = 0.70

    /// The banner's stops (`Facelift.Gradients.duskStops`).
    public static let groundStops: [UInt32] = [0xFFE3EC, 0xF9A8C9, 0xFFCBA4, 0xCDB4F6]

    /// A 20 pt number over a 10.5 pt label.
    static let statsRow = 39.0
    static let nameLine = 1.333

    /// Stats over buttons: the tallest it gets at the standard text size.
    public static var height: Double {
        top + avatarRow + nameGap + nameSize * nameLine + statsGap + statsRow + buttonsGap + button + bottom
    }
}
