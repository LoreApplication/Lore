import Foundation
import Contacts

enum ContactPermission { case notDetermined, granted, denied }

/// Reads the device address book and produces normalized phone numbers
/// for matching against registered Lore users.
struct ContactSync {

    static func permissionStatus() -> ContactPermission {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    static func requestAccess() async -> Bool {
        let store = CNContactStore()
        return (try? await store.requestAccess(for: .contacts)) ?? false
    }

    /// Returns a de-duplicated set of normalized phone numbers from all contacts.
    /// We generate a few normalized variants per number to maximize match rate
    /// against however users stored their own phone at signup.
    static func fetchNormalizedPhones() async -> [String] {
        let store = CNContactStore()
        let keys = [CNContactPhoneNumbersKey as CNKeyDescriptor]
        let request = CNContactFetchRequest(keysToFetch: keys)

        var phones = Set<String>()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try store.enumerateContacts(with: request) { contact, _ in
                        for number in contact.phoneNumbers {
                            for variant in normalizeVariants(number.value.stringValue) {
                                phones.insert(variant)
                            }
                        }
                    }
                } catch {
                    // Return what we have, but say that the read stopped early.
                    ErrorReporter.shared.report(error, source: "contacts.enumerate")
                }
                cont.resume()
            }
        }
        return Array(phones)
    }

    /// Produces match candidates: digits-only, last-10, and +1 E.164 forms.
    static func normalizeVariants(_ raw: String) -> [String] {
        let digits = raw.filter { $0.isNumber }
        guard digits.count >= 7 else { return [] }
        var out = Set<String>()
        out.insert(digits)
        if digits.count >= 10 {
            let last10 = String(digits.suffix(10))
            out.insert(last10)
            out.insert("+1\(last10)")           // US E.164
            out.insert("1\(last10)")
        }
        if raw.hasPrefix("+") { out.insert("+\(digits)") }  // already E.164
        return Array(out)
    }
}
