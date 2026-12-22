import Foundation

/// What a photo picker says about photos it couldn't open (an original only in iCloud, with no
/// signal). They used to be left out with nothing said.
public enum PickedPhotoCopy {
    public static func missed(_ count: Int) -> String {
        "\(photos(count)) couldn't be loaded. Check your connection and pick \(count == 1 ? "it" : "them") again."
    }

    /// The same for "Add past nights", where the night is already saved and the photos can be
    /// added on its page.
    public static func missedInImport(_ count: Int) -> String {
        "\(photos(count)) couldn't be read from your library. You can add \(count == 1 ? "it" : "them") on the night."
    }

    private static func photos(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count) photos" }
}
