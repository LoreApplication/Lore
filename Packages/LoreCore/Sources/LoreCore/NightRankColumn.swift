import Foundation

/// The rank column in a list of night rows. Every row in one list gets the same width, so the
/// titles line up, and that width holds the list's widest rank at the current text size, so 100
/// and up is never cut off. It is never narrower than the column was (a scaled 24 pt, at most
/// 40), so a list of 1–99 looks exactly as before. Main's column was that minimum and nothing
/// more, which cut "128" off at the accessibility sizes.
public enum NightRankColumn {
    /// How many digits `rank` has (0 for none).
    public static func digits(_ rank: Int?) -> Int {
        guard let rank else { return 0 }
        return String(abs(rank)).count
    }

    /// The digits the column is sized for: the widest rank's, and never fewer than two.
    public static func templateDigits(widestRank: Int?) -> Int {
        max(2, digits(widestRank))
    }

    /// What the column is measured with: "00", "000", "0000"…
    public static func template(widestRank: Int?) -> String {
        String(repeating: "0", count: templateDigits(widestRank: widestRank))
    }

    /// The column's width: `minimum`, or the measured width of the template (`templateWidth`,
    /// at the current text size) when that is more.
    public static func width(minimum: Double, templateWidth: Double) -> Double {
        max(minimum, templateWidth.rounded(.up))
    }
}

/// The stop caption under a share-editor photo tile (a fixed-width tile).
public enum TileCaptionSize {
    /// The share of the tile's width the longest word may use, leaving room for the gap between
    /// UIKit's measurement and SwiftUI's layout.
    public static let fitShare = 0.92

    /// The caption's point size: `scaled` (its size at this text size), made smaller only when the
    /// longest word would not fit the tile's width, so a word like "Employees" isn't broken
    /// mid-word. `longestWordWidth` is that word's width at `scaled`. Never below `floor`.
    public static func pointSize(scaled: Double, longestWordWidth: Double, tileWidth: Double,
                                 floor: Double) -> Double {
        // The caller measures with UIKit, and SwiftUI lays the same word out a few percent
        // wider (noah-mac run: "Employees" measured to fit 76 pt but drew 77.3 pt). Keep the
        // word within `fitShare` of the tile so it never wraps mid-word.
        let usable = tileWidth * fitShare
        guard longestWordWidth > usable, longestWordWidth > 0 else { return scaled }
        let fit = scaled * (usable / longestWordWidth)
        return max(floor, min(scaled, fit))
    }

    /// The caption's longest word (by characters; the caller measures it).
    public static func longestWord(_ caption: String) -> String {
        caption.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            .max(by: { $0.count < $1.count }) ?? ""
    }
}

/// Edit profile's controls while it saves or a photo is uploading. Pure, so it can be tested.
public struct EditProfileStatus: Equatable, Sendable {
    /// Save was tapped and hasn't finished (it may be waiting for a photo upload).
    public var savingProfile: Bool
    /// A photo picked in this sheet is uploading.
    public var uploadingHere: Bool
    /// A photo changed from the photo viewer is still loading, uploading or saving.
    public var photoChangeInFlight: Bool

    public init(savingProfile: Bool, uploadingHere: Bool, photoChangeInFlight: Bool) {
        self.savingProfile = savingProfile
        self.uploadingHere = uploadingHere
        self.photoChangeInFlight = photoChangeInFlight
    }

    public static let changePhoto = "Change photo"
    public static let removePhoto = "Remove photo"
    public static let removePhotoQuestion = "Remove your photo?"
    public static let removePhotoMessage = "Your initial shows instead once you tap Save profile."
    public static let savingPhotoLine = "Saving your new photo…"
    public static let savingPhotoLabel = "Saving your new photo"

    public var saveTitle: String { savingProfile ? "Saving…" : "Save profile" }
    /// Save waits for a viewer photo itself, so only its own save and this sheet's upload block it.
    public var saveDisabled: Bool { savingProfile || uploadingHere }
    /// The name, bio and tastes can't change while Save is going: it sent them as they were at the
    /// tap, and anything typed after would look saved without being saved.
    public var fieldsDisabled: Bool { savingProfile }
    /// Cancel and swipe-down are off while Save is going: a Cancel then would put fields back
    /// under a save that still reports success.
    public var canCancel: Bool { !savingProfile }
    public var showsSpinner: Bool { uploadingHere || photoChangeInFlight }
    /// No second photo while one is saving, or while the profile saves.
    public var pickerDisabled: Bool { photoChangeInFlight || uploadingHere || savingProfile }
    /// The line under the photo.
    public var photoLine: String { photoChangeInFlight ? Self.savingPhotoLine : Self.changePhoto }
    /// VoiceOver's name for the camera button.
    public var cameraLabel: String { photoChangeInFlight ? Self.savingPhotoLabel : Self.changePhoto }
    /// What VoiceOver says when the sheet shows a photo still saving.
    public var announcement: String? { photoChangeInFlight ? Self.savingPhotoLabel : nil }
}
