import CoreGraphics

/// The share card's canvas, in points, and how it behaves on a screen with buttons around it.
///
/// The card is a picture. Its background is drawn well past its edges (the vignette is 2.4 cards
/// wide and 1.8 tall) and cut to the card with `.clipped()`, which cuts what you see but not what
/// takes taps. On the add flow's last page the unseen part lay over the top row, and Done, at the
/// top right, did nothing on a night with photos.
public enum ShareCardCanvas {
    /// 9:16; the export renders it at 3x (1080x1920).
    public static let size = CGSize(width: 360, height: 640)

    /// The vignette over a photo background, in the card's own points: far bigger than the card, so
    /// only its soft middle shows.
    public static let vignette = CGRect(x: size.width / 2 - size.width * 1.2,
                                        y: size.height * 0.55 - size.height * 0.9,
                                        width: size.width * 2.4, height: size.height * 1.8)

    /// Whether the card takes taps. Never: nothing on it can be tapped, and what it draws past its
    /// edges would take them from the buttons around it.
    public static let takesTaps = false
}
