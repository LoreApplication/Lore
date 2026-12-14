import Foundation

// The profile photo in a profile's header. Tapping it opens the photo (your own, or a friend's),
// or, on your own profile with no photo yet, the photo picker. Pure, so the decisions are tested
// without the app.

/// What a tap on a profile's avatar does.
public enum AvatarTapAction: Equatable {
    /// The full-screen viewer. `canEdit` adds Change photo and Edit profile (your own profile).
    case openViewer(canEdit: Bool)
    /// Your own profile with no photo: the photo picker, straight away ("Add a photo").
    case pickPhoto
    /// A friend with no photo: the letter avatar isn't a button.
    case nothing
}

/// True when `url` names a photo. Nil, empty and blank mean the letter avatar.
public func avatarHasPhoto(_ url: String?) -> Bool {
    guard let url else { return false }
    return !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

/// What tapping the avatar does: own + photo opens the viewer with its edit buttons, own + no
/// photo opens the picker, friend + photo opens the viewer to look only, friend + none nothing.
/// `pendingPhoto` is a photo just picked that is still saving: it counts as a photo.
public func avatarTapAction(isOwn: Bool, avatarURL: String?, pendingPhoto: Bool = false) -> AvatarTapAction {
    let hasPhoto = pendingPhoto || avatarHasPhoto(avatarURL)
    switch (isOwn, hasPhoto) {
    case (true, true): return .openViewer(canEdit: true)
    case (true, false): return .pickPhoto
    case (false, true): return .openViewer(canEdit: false)
    case (false, false): return .nothing
    }
}

extension AvatarTapAction {
    /// VoiceOver's label for the avatar button. Nil when it isn't a button.
    public var accessibilityLabel: String? {
        self == .nothing ? nil : "Profile photo"
    }

    /// VoiceOver's hint: what the tap will do.
    public var accessibilityHint: String? {
        switch self {
        case .openViewer(canEdit: true): return "Opens your photo"
        case .openViewer(canEdit: false): return "Opens their photo"
        case .pickPhoto: return "Add a photo"
        case .nothing: return nil
        }
    }
}

/// The viewer's buttons along the bottom, left to right. A friend's photo has none.
public enum AvatarViewerButton: Equatable, CaseIterable {
    case changePhoto
    case editProfile

    public var title: String {
        switch self {
        case .changePhoto: return "Change photo"
        case .editProfile: return "Edit profile"
        }
    }

    public static func buttons(canEdit: Bool) -> [AvatarViewerButton] {
        canEdit ? [.changePhoto, .editProfile] : []
    }
}

// MARK: Optimistic change

/// How a photo change ended, once its upload and save are done.
public enum AvatarChangeSettlement: Equatable {
    /// A newer change started after this one; leave what's showing alone.
    case superseded
    /// Saved: show the new photo's URL.
    case saved(url: String)
    /// Failed: go back to the photo from before (nil, the letter) and say so briefly.
    case rolledBack(to: String?)
}

/// Numbers each photo change so that only the newest one decides what shows. Picking a second
/// photo before the first has saved must not let the first one's result replace it.
public struct AvatarChangeTracker: Equatable {
    public private(set) var latest = 0

    public init() {}

    /// Starts a change. Keep the token and pass it to `settle`.
    public mutating func begin() -> Int {
        latest += 1
        return latest
    }

    /// Whether `token` is still the newest change (so its pending photo is the one showing).
    public func isLatest(_ token: Int) -> Bool { token == latest }

    /// What to show once change `token` is done: `uploadedURL` is the saved photo, or nil when
    /// the upload or save failed. `previous` is the photo before this change.
    public func settle(_ token: Int, previous: String?, uploadedURL: String?) -> AvatarChangeSettlement {
        guard isLatest(token) else { return .superseded }
        if let uploadedURL, avatarHasPhoto(uploadedURL) { return .saved(url: uploadedURL) }
        return .rolledBack(to: previous)
    }
}

// MARK: Viewer gestures

/// The full-screen photo's pinch, pan and swipe-down-to-close rules.
public enum AvatarViewerGesture {
    public static let minZoom: Double = 1
    public static let maxZoom: Double = 4
    /// A double tap zooms to this (or back to 1).
    public static let doubleTapZoom: Double = 2.5
    /// A downward drag this far (points) closes the viewer.
    public static let dismissDistance: Double = 120
    /// A quicker flick closes it once its predicted end is this far down.
    public static let dismissPredictedDistance: Double = 260

    /// Zoom kept within 1×–4×.
    public static func clampedZoom(_ zoom: Double) -> Double {
        guard zoom.isFinite else { return minZoom }
        return min(max(zoom, minZoom), maxZoom)
    }

    /// Whether the photo is at its fitted size, so a drag means "close" rather than "pan".
    public static func isFitted(_ zoom: Double) -> Bool { zoom <= minZoom + 0.01 }

    /// A drag that ends here closes the viewer: only at the fitted size, only downward, and far
    /// enough (or flicked hard enough).
    public static func shouldDismiss(translationY: Double, predictedEndY: Double, zoom: Double) -> Bool {
        guard isFitted(zoom), translationY > 0 else { return false }
        return translationY >= dismissDistance || predictedEndY >= dismissPredictedDistance
    }

    /// The black backdrop fades as the photo is dragged down, to 40% at 300 pt.
    public static func backdropOpacity(translationY: Double) -> Double {
        let pulled = max(0, translationY)
        return max(0.4, 1 - pulled / 500)
    }

    /// The zoom a double tap goes to from `zoom`.
    public static func doubleTapTarget(from zoom: Double) -> Double {
        isFitted(zoom) ? doubleTapZoom : minZoom
    }

    /// How far a zoomed photo may be panned on each axis: the part that hangs outside the frame.
    public static func maxPan(zoom: Double, length: Double) -> Double {
        max(0, (clampedZoom(zoom) - 1) * length / 2)
    }

    /// `offset` kept within ±`maxPan`.
    public static func clampedPan(_ offset: Double, zoom: Double, length: Double) -> Double {
        let limit = maxPan(zoom: zoom, length: length)
        return min(max(offset, -limit), limit)
    }
}
