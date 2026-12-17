import Foundation

// Lore is 18+ (Ben, Dec 13). Sign up asks Apple's Declared Age Range for one thing: whether the
// person is 18 or over. It's a one-tap system sheet, with no birthday typed, folded into the
// Sign up tap (no screen of its own). Lore keeps only the band ("18+") on the phone. It's never
// shown, never sent to the server and never used for suggestions (docs/emotion-guardrails.md,
// "Data and permissions").
//
// This file is the gate's logic, kept apart from the app so it can be tested: what an answer from
// the system means, what to do next, and the whole flow with the system sheet and the dialogs
// passed in. The app side (`AgeGateModel` in LoreApp/Views/LoginView.swift) asks the system and
// draws the dialogs.

/// The only age facts Lore keeps: which side of 18 someone is on.
public enum AgeBand: String, Codable, Equatable, CaseIterable {
    case adult = "18+"
    case under18 = "under 18"

    /// The band from a shared age range. Apple gives a range around the gates asked for (Lore asks
    /// for 18 only), but in some regions the system uses that region's own gates instead, so a
    /// range can straddle 18 (for example 16 and up). That tells Lore nothing, so it's nil.
    /// - `lowerBound` nil: under the lowest gate.
    /// - `upperBound` nil: at or over the highest gate.
    public static func from(lowerBound: Int?, upperBound: Int?) -> AgeBand? {
        if let lower = lowerBound, lower >= AgeGate.minimumAge { return .adult }
        if let upper = upperBound, upper < AgeGate.minimumAge { return .under18 }
        return nil
    }
}

/// What the system said when asked for the age range.
public enum AgeGateAnswer: Equatable {
    /// The person shared their range (or their region shares it for them).
    case shared(lowerBound: Int?, upperBound: Int?)
    /// The person chose not to share (only possible outside regulated regions).
    case declined
    /// The API can't answer: iOS before 26, no Apple Account, the capability missing, or any
    /// other error.
    case unavailable
}

/// What a dialog of Lore's offers, after the system sheet.
public enum AgeGateDialog: Equatable {
    /// After a first decline: why Lore asks, with "Share age range" (the sheet once more) and
    /// "I'm 18 or older".
    case askAgain
    /// The system can't answer, or was declined twice: "I'm 18 or older", or Cancel.
    case confirm
}

/// What the person tapped in a dialog.
public enum AgeGateChoice: Equatable {
    case shareAgeRange
    case confirmAdult
    case cancel
}

/// How the gate ended.
public enum AgeGateOutcome: Equatable {
    /// Go on with sign up.
    case passed
    /// The system says under 18: no account.
    case under18
    /// The person closed the dialog: back to the form, nothing said.
    case cancelled

    public var passed: Bool { self == .passed }

    /// The line under the form, if any.
    public var message: String? {
        self == .under18 ? AgeGate.under18Message : nil
    }
}

public enum AgeGate {
    /// Lore's minimum age, and the one gate asked of the system.
    public static let minimumAge = 18

    // MARK: Copy (one line each, no guilt: docs/emotion-guardrails.md)

    public static let askAgainTitle = "Lore is for 18 and up"
    public static let askAgainMessage = "Apple can tell Lore you're 18 or older, and nothing else: no birthday, no exact age."
    public static let shareAction = "Share age range"
    public static let confirmTitle = "Are you 18 or older?"
    public static let confirmMessage = "Lore is for people 18 and up."
    public static let confirmAction = "I'm 18 or older"
    public static let cancelAction = "Cancel"
    public static let under18Message = "Lore is for people 18 and up."

    /// What to do after the system's answer.
    public enum Step: Equatable {
        case pass
        case block
        case show(AgeGateDialog)
    }

    /// The next step after an answer from the system.
    /// - Shared, 18 or over: pass. Under 18: block (never offer "I'm 18 or older" then).
    /// - Shared but the range straddles 18: the system can't say, so ask (`confirm`).
    /// - Declined the first time: say why and offer the sheet once more (`askAgain`), with
    ///   "I'm 18 or older" right there so nobody has to decline twice.
    /// - Declined again, or unavailable: `confirm`.
    public static func step(after answer: AgeGateAnswer, declinesBefore: Int) -> Step {
        switch answer {
        case let .shared(lower, upper):
            switch AgeBand.from(lowerBound: lower, upperBound: upper) {
            case .adult: return .pass
            case .under18: return .block
            case nil: return .show(.confirm)
            }
        case .declined:
            return .show(declinesBefore == 0 ? .askAgain : .confirm)
        case .unavailable:
            return .show(.confirm)
        }
    }

    /// The whole gate, with the system sheet (`ask`) and Lore's dialogs (`show`) passed in.
    /// - A band already kept on this phone as 18+ passes at once (a sign up that failed for
    ///   another reason, like a taken username, doesn't ask again).
    /// - An 18+ answer, from the system or "I'm 18 or older", is kept with `keep`. Nothing else
    ///   is kept: an under-18 answer isn't stored, so a corrected age in Settings works next time.
    /// - The sheet is shown at most twice.
    public static func run(kept: AgeBand?,
                           ask: () async -> AgeGateAnswer,
                           show: (AgeGateDialog) async -> AgeGateChoice,
                           keep: (AgeBand) -> Void) async -> AgeGateOutcome {
        if kept == .adult { return .passed }
        var declines = 0
        var answer = await ask()
        while true {
            switch step(after: answer, declinesBefore: declines) {
            case .pass:
                keep(.adult)
                return .passed
            case .block:
                return .under18
            case let .show(dialog):
                if answer == .declined { declines += 1 }
                switch await show(dialog) {
                case .confirmAdult:
                    keep(.adult)
                    return .passed
                case .cancel:
                    return .cancelled
                case .shareAgeRange:
                    // Only `askAgain` offers it. From `confirm` it's treated as a cancel.
                    guard dialog == .askAgain else { return .cancelled }
                    answer = await ask()
                }
            }
        }
    }
}

/// The band kept on this phone, in UserDefaults under one key. Only "18+" is ever written.
public struct AgeBandStore {
    public static let key = "lore.ageBand"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var band: AgeBand? {
        defaults.string(forKey: Self.key).flatMap(AgeBand.init(rawValue:))
    }

    public func keep(_ band: AgeBand) {
        guard band == .adult else { return }
        defaults.set(band.rawValue, forKey: Self.key)
    }
}
