import Foundation

/// A chip's measured size, as `WrapHStack` (in the app) passes it in.
public struct ChipSize: Equatable {
    public var width: Double
    public var height: Double
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// Where one chip goes, relative to the top-left of the chip rows.
public struct ChipFrame: Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    /// 0 for the first row.
    public var row: Int
    public init(x: Double, y: Double, width: Double, height: Double, row: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.row = row
    }
}

public struct ChipRowLayout: Equatable {
    /// One frame per chip, in the order given.
    public var frames: [ChipFrame]
    /// Width of the widest row.
    public var width: Double
    /// Height of all the rows, with `spacing` between them.
    public var height: Double
}

/// Lays chips out left to right, starting a new row when the next chip doesn't fit in
/// `maxWidth`. A chip wider than `maxWidth` is narrowed to it (its text truncates) so a long
/// stop name can't run off the screen. Pass `.infinity` when the width is unbounded.
public func chipRowLayout(_ sizes: [ChipSize], maxWidth: Double, spacing: Double) -> ChipRowLayout {
    let limit = max(0, maxWidth)
    var frames: [ChipFrame] = []
    var x = 0.0, y = 0.0, lineHeight = 0.0, row = 0, widest = 0.0
    for size in sizes {
        let width = min(max(0, size.width), limit)
        if x > 0, x + width > limit {
            x = 0
            y += lineHeight + spacing
            lineHeight = 0
            row += 1
        }
        frames.append(ChipFrame(x: x, y: y, width: width, height: size.height, row: row))
        widest = max(widest, x + width)
        x += width + spacing
        lineHeight = max(lineHeight, size.height)
    }
    return ChipRowLayout(frames: frames, width: widest, height: frames.isEmpty ? 0 : y + lineHeight)
}
