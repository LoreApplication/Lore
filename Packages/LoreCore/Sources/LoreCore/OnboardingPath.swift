import Foundation

/// A new account's first steps end with Add past nights (connect calendar and photos), whichever
/// way they leave the intro:
/// - "Find friends first" → Find friends → Add past nights.
/// - "Log last night" → last night, logged or closed without logging → Add past nights.
/// Noah (Dec 16): skipping last night used to skip the rest of onboarding.
public enum OnboardingPath {
    /// What follows a sheet or cover closing.
    public enum Next: Equatable {
        /// Add past nights: connect calendar and photos.
        case pastNights
        /// The usual: back to the app, where What's New may be due. (The Always location sheet this
        /// is named for is a row now, `PermissionNudgeRule`.)
        case alwaysAsk
        /// Nothing yet: another screen (the add flow) is opening, and its close decides.
        case wait
    }

    /// After the add flow or the morning draft closes. `pastNightsPending`: onboarding's
    /// "Log last night" led here. `addFlowOpening`: the draft's "Review and post" is opening New
    /// night out. Logged or not doesn't matter: Add past nights comes next either way.
    public static func next(pastNightsPending: Bool, addFlowOpening: Bool = false) -> Next {
        guard pastNightsPending else { return .alwaysAsk }
        return addFlowOpening ? .wait : .pastNights
    }
}
