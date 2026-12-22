/// How tall Explore's sheet rests. It keeps to its share of the screen (`cap`) unless that would
/// cut off the night cards: then it grows to show them whole, up to `ceiling`.
public enum ExploreRestingSheet {
    /// The room kept under the last row when the sheet grows to show it.
    public static let clearance = 12.0

    /// What has to show: `fit` (the measured peek) less all but `clearance` of the empty
    /// `bottomRoom` at its end.
    static func content(fit: Double, bottomRoom: Double) -> Double {
        fit - max(0, bottomRoom - clearance)
    }

    public static func height(fit: Double, cap: Double, ceiling: Double, bottomRoom: Double) -> Double {
        min(fit, max(cap, min(content(fit: fit, bottomRoom: bottomRoom), ceiling)))
    }

    /// Whether a sheet this tall shows the whole peek, so it needn't scroll.
    public static func fits(height: Double, fit: Double, bottomRoom: Double) -> Bool {
        height >= content(fit: fit, bottomRoom: bottomRoom)
    }
}
