import Foundation

/// Where a full-screen photo pager should stand after its photo list changes under it.
///
/// The night page lists its photos cover first, so "Set as cover" in the open pager reorders
/// the list. The pager kept its old position, so it jumped to a different photo (with its own
/// "Set as cover" button, inviting a second, wrong tap). It now follows the photo it was on to
/// its new place. If that photo is gone, it stays at the same position, kept in range.
public func photoPagerIndex(following oldURLs: [String], at index: Int, in newURLs: [String]) -> Int {
    guard !newURLs.isEmpty else { return 0 }
    if oldURLs.indices.contains(index), let moved = newURLs.firstIndex(of: oldURLs[index]) {
        return moved
    }
    return min(max(index, 0), newURLs.count - 1)
}

/// Where the pager goes when the photo at `index` is deleted: the next of `pages` (the positions
/// still shown), else the one before it. Nil when it was the only one, and the pager closes.
public func photoPagerIndex(afterDeleting index: Int, from pages: [Int]) -> Int? {
    let left = pages.filter { $0 != index }
    return left.first { $0 > index } ?? left.last
}

/// True when every photo the profile's #1 night card asked for has loaded, so the drawn card
/// can be kept for the session. A card drawn offline, or with a photo that failed, is shown
/// but not kept, so the next Profile visit draws it again with its photos.
public func heroCardRenderIsComplete(requestedURLs: [String], loadedURLs: Set<String>) -> Bool {
    requestedURLs.allSatisfy(loadedURLs.contains)
}
