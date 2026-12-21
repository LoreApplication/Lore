import Foundation

// MARK: - Which frames of a clip to read
//
// A video clip, and the short clip inside a Live Photo, are dozens of pictures of the same moment.
// Deepvision reads a few of them like photos: for the words on a sign and for what the scene is.
// Which few is decided here, with nothing from a device: where in the clip to look
// (`VideoKeyframes.times`), and which of the frames found there are worth reading (`sharpest`: a
// phone swinging round is mostly blur). AVFoundation pulls the frames out
// (`DeepvisionVideo.keyframes`, in DeepvisionVision).
//
// Frames are looked at on the phone, used for the guess and dropped: never stored, logged or sent.

public enum VideoKeyframes {
    /// How many frames of a clip are pulled out to measure.
    public static let candidates = 8
    /// How many of those are read.
    public static let keep = 2
    /// The first and last of a clip, as a share of its length, are skipped: the phone coming up,
    /// and going back in the pocket.
    static let edge = 0.08
    /// Frames closer together than this share of the clip are the same picture twice.
    static let minSpacing = 0.15
    /// A clip shorter than this (seconds) is one moment: its middle.
    static let shortClip = 1.0

    /// Where to look in a clip `duration` seconds long: `count` times (seconds from its start),
    /// spread evenly between its edges. One time, the middle, for a very short clip. Empty for a
    /// clip with no length.
    public static func times(duration: Double, count: Int = candidates) -> [Double] {
        guard duration.isFinite, duration > 0, count > 0 else { return [] }
        if duration < shortClip || count == 1 { return [duration / 2] }
        let start = duration * edge, end = duration * (1 - edge)
        return (0..<count).map { start + (end - start) * Double($0) / Double(count - 1) }
    }

    /// The frames to read, as places in `frames`: the `count` sharpest that aren't bunched together
    /// (`minSpacing` of the clip apart), in the order they come in the clip. A frame that couldn't
    /// be measured comes after any that could.
    public static func sharpest(_ frames: [(time: Double, sharpness: Double?)], duration: Double,
                                count: Int = keep) -> [Int] {
        guard count > 0, !frames.isEmpty else { return [] }
        let order = frames.indices.sorted { a, b in
            switch (frames[a].sharpness, frames[b].sharpness) {
            case let (x?, y?): return x != y ? x > y : a < b
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a < b
            }
        }
        let apart = max(0, duration) * minSpacing
        var picked: [Int] = []
        for i in order where picked.count < count {
            if picked.allSatisfy({ abs(frames[$0].time - frames[i].time) >= apart }) { picked.append(i) }
        }
        // A short clip may not have `count` frames that far apart: the next sharpest fill in.
        for i in order where picked.count < count && !picked.contains(i) { picked.append(i) }
        return picked.sorted()
    }
}

// MARK: - Live Photos in a folder

/// A Live Photo copied off a phone is two files with one name: the still ("IMG_4021.HEIC") and its
/// short clip ("IMG_4021.MOV"). The clip isn't another moment of the night: it's the same one, so
/// it isn't counted as media of its own. Its frames are read with the photo.
public enum LivePhotoPairs {
    /// The longest a Live Photo's clip runs (seconds), with room to spare. A longer clip with a
    /// photo's name is a video that happens to share it.
    public static let maxClipSeconds = 6.0

    /// The clips in `fileNames` that are a photo's Live Photo clip, by clip name, with the photo
    /// each belongs to: the same name before the extension (any case), one a photo and one a video.
    public static func pairs(_ fileNames: [String]) -> [String: String] {
        func stem(_ name: String) -> String { ((name as NSString).deletingPathExtension).lowercased() }
        var photos: [String: String] = [:]
        for name in fileNames.sorted() where HarnessMediaKind.of(fileName: name) == .photo {
            if photos[stem(name)] == nil { photos[stem(name)] = name }
        }
        var out: [String: String] = [:]
        for name in fileNames where HarnessMediaKind.of(fileName: name) == .video {
            if let photo = photos[stem(name)] { out[name] = photo }
        }
        return out
    }
}
