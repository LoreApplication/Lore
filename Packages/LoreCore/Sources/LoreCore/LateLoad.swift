import Foundation

/// What a field shows when the server's answer lands after you opened the form, and maybe after you
/// started typing in it. What you did stays; anything you haven't touched takes the server's value.
public enum LateLoad {
    /// A text field or a photo. `openedWith` is what the form opened with, or nil with no form open.
    public static func field<Value: Equatable>(shown: Value, openedWith: Value?, loaded: Value) -> Value {
        guard let openedWith, shown != openedWith else { return loaded }
        return shown
    }

    /// Tags you tick on and off. Your taps are applied to the server's tags instead of replacing
    /// them: ticking one before the rest had loaded must not drop the rest on Save.
    public static func tags(shown: [String], openedWith: [String]?, loaded: [String]) -> [String] {
        guard let openedWith, shown != openedWith else { return loaded }
        let removed = Set(openedWith).subtracting(shown)
        let kept = loaded.filter { !removed.contains($0) }
        return kept + shown.filter { !openedWith.contains($0) && !kept.contains($0) }
    }
}
