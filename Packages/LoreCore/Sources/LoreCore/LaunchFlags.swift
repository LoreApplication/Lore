import Foundation

/// Compile-time switches from #205 (overlapping nights), off. #200's QR code and ask-a-friend
/// flags went with the add sheet they lived in (the Who was there search replaced it).
/// Named `LaunchFlags` in this test build because #198 already defines `FeatureFlags` (a struct).
public enum LaunchFlags {
    public static let overlappingNights = false
}
