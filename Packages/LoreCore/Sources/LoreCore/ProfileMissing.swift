import Foundation

/// What your profile still needs so people can tell it's you: "Sam" with no photo could be any Sam
/// (Noah, Dec 28 2026). One quiet row on your own profile says so until it's filled in. Never on
/// anybody else's, no count and no push.
public struct ProfileMissing: Equatable, Sendable {
    public let photo: Bool
    public let lastName: Bool

    /// Nil when nothing is missing.
    public init?(displayName: String, hasPhoto: Bool) {
        photo = !hasPhoto
        lastName = displayName.split(whereSeparator: \.isWhitespace).count < 2
        if !photo, !lastName { return nil }
    }

    /// Only the photo is missing: Add opens the photo picker, not all of Edit profile.
    public var opensPicker: Bool { photo && !lastName }

    public var title: String {
        switch (photo, lastName) {
        case (true, true): return "Add a photo and your last name"
        case (true, false): return "Add a photo"
        default: return "Add your last name"
        }
    }
    public static let detail = "So friends know it's you"
    public static let action = "Add"
}
