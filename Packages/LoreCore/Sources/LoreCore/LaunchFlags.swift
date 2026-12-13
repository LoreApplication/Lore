import Foundation

/// Compile-time switches from #200 (people icons) and #205 (overlapping nights), all off.
/// Named `LaunchFlags` in this test build because #198 already defines `FeatureFlags` (a struct).
public enum LaunchFlags {
    public static let inviteQRCode = false
    public static let askFriendToInvite = false
    public static let overlappingNights = false
}
