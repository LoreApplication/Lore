import Foundation

/// Compile-time switches for work that is merged but not launched yet, so main stays shippable.
/// #205's overlapping nights stay off. #200's QR code and ask-a-friend flags went with the add
/// sheet they lived in (the Who was there search replaced it). Named `LaunchFlags` because #198
/// defines `FeatureFlags` (a struct).
public enum LaunchFlags {
    /// Overlapping nights: "New group from here" on Who was there?, one "Add the 2 stops I was at"
    /// on a friend's night (in place of Rank it too), the shared night's verdict line and route with
    /// faces, the "both at Le Bain" moment, morning "You too?" lines and the group share card. Needs the
    /// overlapping-nights functions on the server (`add_stop_to_my_night`, the shared night read).
    public static let overlappingNights = false
}
