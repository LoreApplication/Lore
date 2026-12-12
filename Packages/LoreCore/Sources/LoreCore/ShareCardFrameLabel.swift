import Foundation

/// Which stop's name goes on each of the share card's photo frames.
public enum ShareCardFrameLabel {
    /// The index into `venueNames` of the stop named on frame `frame`, or nil when the frame gets no
    /// label. The photo's own stop (`photoStop`) wins when it has one, otherwise it's the stop at the
    /// frame's position. With no stop there, or a stop whose name is blank, there is nothing to
    /// name: the card is what gets shared, so it never fills the gap with a prompt.
    public static func venueIndex(frame: Int, photoStop: Int?, venueNames: [String]) -> Int? {
        var index = frame
        if let photoStop, venueNames.indices.contains(photoStop) { index = photoStop }
        guard venueNames.indices.contains(index),
              !venueNames[index].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return index
    }
}
