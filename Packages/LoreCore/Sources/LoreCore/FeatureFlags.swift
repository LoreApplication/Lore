import Foundation

/// Features that are built but switched off. Flip one here to turn it on everywhere.
public enum FeatureFlags {
    /// "Show a QR code" of someone's invite link on "Add by name" (Who was there?).
    public static let inviteQRCode = false
    /// "Ask <friend> to invite them" on "Add by name": a share-sheet text to a Lore user already
    /// on the night, asking them to pass the invite link on.
    public static let askFriendToInvite = false
}
