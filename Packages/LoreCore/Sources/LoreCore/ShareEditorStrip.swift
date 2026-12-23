import Foundation

// The simpler share editor (Noah's Dec 20 handoff): one photo strip where a tap puts a photo on
// the card or takes it off and a star marks the Main photo, one short helper line, and the
// rarely used frame order behind one Options control. The card itself, and what it looks like
// when shared, don't change.

public enum ShareEditorStrip {
    /// The strip's one helper line, before and after the star glyph the app draws between them:
    /// "Tap a photo to add it or take it off. ★ is the Main photo."
    public static let helpLead = "Tap a photo to add it or take it off. "
    public static let helpTail = " is the Main photo."
    /// The whole line, as VoiceOver reads it (the star spoken as a word).
    public static let helpSpoken = "Tap a photo to add it or take it off. The starred one is the Main photo."

    /// The photo card holds one photo, so its strip has nothing to order or star.
    public static let onePhotoTitle = "Photo"
    public static let onePhotoHelp = "Tap a photo to put it on the card."
    public static func spokenOnePhoto(on: Bool) -> String { on ? "On the card" : "Not on the card" }

    /// The one control the rarely used choices sit behind.
    public static let optionsTitle = "Options"
    /// Inside Options: the frames on the card, in order, with the arrows.
    public static let orderTitle = "Order on the card"
    public static let orderHelp = "The arrows change the order. The first frame is the Main photo."

    /// The library button under the strip.
    public static let addFromLibrary = "Add from your library"
    /// Under the strip once a library photo is in it.
    public static let libraryNote = "Library photos go on this card only, not on the night."
    public static let noNightPhotos = "No photos on this night yet."

    /// What a photo in the strip shows.
    public enum Mark: Equatable {
        /// Not on the card.
        case off
        /// On the card as the Main photo (frame 1): the filled star.
        case main
        /// On the card in frame `n` (2, 3, 4…), with the star to make it Main.
        case frame(Int)
    }

    /// The mark for a photo at `position` on the card (0-based; nil when it isn't on the card).
    public static func mark(position: Int?) -> Mark {
        guard let position, position >= 0 else { return .off }
        return position == 0 ? .main : .frame(position + 1)
    }

    /// Whether the photo's star is a button that makes it the Main photo: only for a photo on the
    /// card that isn't Main already. A photo off the card has no star; a tap puts it on.
    public static func starMakesMain(_ mark: Mark) -> Bool {
        if case .frame = mark { return true }
        return false
    }

    /// What VoiceOver says about the photo's place on the card.
    public static func spokenState(_ mark: Mark) -> String {
        switch mark {
        case .off: return "Not on the card"
        case .main: return "On the card, Main photo"
        case .frame(let n): return "On the card, frame \(n)"
        }
    }

    /// The strip, in order: the night's photos first (each once, as the night has them), then the
    /// library photos added here (newest first, as they're kept). A key in both lists shows once.
    public static func order(nightPhotos: [String], libraryPhotos: [String]) -> [String] {
        var seen = Set<String>()
        return (nightPhotos + libraryPhotos).filter { seen.insert($0).inserted }
    }

    /// Whether the library note shows: only once a library photo is in the strip.
    public static func showsLibraryNote(libraryCount: Int) -> Bool { libraryCount > 0 }
}
