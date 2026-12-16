import Foundation

/// How the share card arranges its torn photo frames. The card picks it from the photo count;
/// nobody chooses it. Each layout has `maxPhotos` frames.
public enum CardLayout: CaseIterable, Equatable {
    /// One big frame in the middle, the next ones piled on top of it. Later frames cover the
    /// labels of earlier ones, so it only suits a single photo.
    case stack
    /// Frames staggered down the card, left then right. Two fill it diagonally; a third and
    /// fourth run past the bottom of the collage and get cut off.
    case column
    /// A loose two-by-two grid. With three or four photos it is the only layout that keeps
    /// every frame and stop label on the card.
    case scatter

    /// The most photos a card holds: every layout has this many frames.
    public static let maxPhotos = 4

    /// The layout for a card with `photoCount` photos: none or one is `stack` (one frame in the
    /// middle; with none the card draws its empty frame there), two is `column`, three or more
    /// is `scatter`.
    public static func forPhotoCount(_ photoCount: Int) -> CardLayout {
        switch photoCount {
        case ..<2: return .stack
        case 2: return .column
        default: return .scatter
        }
    }
}
