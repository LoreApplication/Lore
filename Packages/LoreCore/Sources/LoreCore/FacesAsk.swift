import Foundation

/// "Looks like you were out with people. Who were they?": what "Who was there?" says when the night's
/// photos have at least two faces in them and nobody is on it yet. The same question in other words, in the same places:
/// it never adds an ask, and it never says or guesses who anyone is.
public enum FacesAsk {
    public static let lead = "Looks like you were out with people."
    public static let question = "Who were they?"
    public static let title = "\(lead) \(question)"

    /// The faces a night's photos need, all together (Ben, Dec 30 2026). One face, as in a solo selfie or a
    /// photo of just one person, keeps the usual "Who was there?".
    public static let minFaces = 2

    /// Whether the question is asked this way.
    /// - faces: how many were found. Zero when there were none, no photos, or the phone couldn't look.
    /// - offered: the night asks at all (not an Only me night, nor a friend's you ranked).
    /// - opened: "Who was there?" has been opened since this night was ranked: it's plain after that.
    /// - onNight: how many people are on the night.
    public static func asks(faces: Int, offered: Bool, opened: Bool = false, onNight: Int) -> Bool {
        faces >= minFaces && offered && !opened && onNight == 0
    }
}
