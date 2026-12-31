import Foundation

/// A night's name is the person's to give. Lore no longer fills in "Noah's Friday night"
/// (or any other default) when a night is created or saved.
public enum NightName {
    /// Inline prompt while the name field is blank.
    public static let prompt = "Give this night a name"
    /// Placeholder in the empty field. Hint only: never saved as the night's name.
    public static let placeholder = "Type a name"

    /// The name as it would be saved: one line, whitespace trimmed.
    public static func saved(_ title: String) -> String {
        singleLineText(title)
    }

    /// True when `title` has a non-blank name after trimming.
    public static func isNamed(_ title: String) -> Bool {
        !saved(title).isEmpty
    }
}
