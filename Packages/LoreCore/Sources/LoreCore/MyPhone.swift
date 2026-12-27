import Foundation

/// Your own phone number in Edit profile: sign-up's optional field, changed or removed later.
/// The server's half is supabase/migrations/20261227200000_my_phone.sql.
public enum MyPhone {
    public static let label = "Phone (optional)"
    public static let placeholder = "(555) 555-5555"
    /// Why Lore asks. Strictly true: matching contacts is the only thing the number is used for.
    public static let note = "It lets people who have your number in their contacts find you on Lore."
    public static let failed = "Couldn't save your phone number. Try again."
    static let notANumber = "That doesn't look like a phone number. Check it and try again."

    /// The stored number as the field shows it: "(212) 555-0101", "+44 7700900123".
    public static func shown(_ stored: String?) -> String {
        guard let stored, let number = PhoneNumber.e164(stored) else { return stored ?? "" }
        return PhoneNumber.formatted(number.hasPrefix("+1") ? String(number.dropFirst(2)) : number)
    }

    public enum Change: Equatable, Sendable {
        case none, remove
        case set(String)
        case problem(String)
    }

    /// What Save does about the field.
    public static func change(stored: String?, typed: String) -> Change {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed == shown(stored).trimmingCharacters(in: .whitespacesAndNewlines) { return .none }
        if typed.isEmpty { return .remove }
        guard let number = PhoneNumber.e164(typed) else {
            let hasDigits = typed.contains { $0.isASCII && $0.isNumber }
            return .problem(hasDigits ? PhoneNumber.problem(typed) ?? notANumber : notANumber)
        }
        return number == stored.flatMap(PhoneNumber.e164) ? .none : .set(number)
    }

    /// What `set_my_phone` answers.
    public enum Answer: String, Sendable {
        case saved, taken, invalid, limit

        /// The line to show, or nil when it's done. Never whose number it is.
        public var problem: String? {
            switch self {
            case .saved: return nil
            case .taken: return "That number is already on another Lore account."
            case .invalid: return MyPhone.notANumber
            case .limit: return "That's a lot of numbers for one day. Try again tomorrow."
            }
        }
    }
}
