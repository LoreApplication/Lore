import Foundation

/// Features that are built but switched off. Flip one here to turn it on everywhere.
public enum FeatureFlags {
    /// "Show a QR code" of someone's invite link on "Add by name" (Who was there?).
    public static let inviteQRCode = false
    /// "Ask <friend> to invite them" on "Add by name": a share-sheet text to a Lore user already
    /// on the night, asking them to pass the invite link on.
    public static let askFriendToInvite = false
    /// Overlapping nights: who was at each stop ("Not everyone at every stop?"), "+ Add to my
    /// night" on a friend's night (in place of Rank it too), the shared night's people, rank chips
    /// and night map, morning "You too?" suggestions and the group share card. Needs the
    /// `add_stop_to_my_night`, `fetch_shared_night` and `set_stop_people` functions on the server.
    public static let overlappingNights = false
}
