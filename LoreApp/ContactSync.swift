import Foundation
@preconcurrency import Contacts

enum ContactPermission {
    case notDetermined, granted, denied
    /// iOS 18's "Select Contacts": Lore sees only the ones picked.
    case limited

    var canRead: Bool { self == .granted || self == .limited }
}

/// Where Find friends gets contacts from: the phone, or a test's stand-in.
struct ContactSource {
    var status: () -> ContactPermission = ContactSync.permissionStatus
    var request: () async -> Bool = ContactSync.requestAccess
    var fetch: () async -> [DeviceContact] = ContactSync.fetchContacts
}

/// A person from the device address book who can be texted an invite.
/// Names and identifiers stay on the device; only normalized numbers are
/// sent for matching (see `SupabaseAPI.matchContacts`).
struct DeviceContact: Identifiable, Hashable {
    let id: String            // CNContact.identifier
    let name: String          // falls back to the number when the card has no name
    let phone: String         // the number an invite text goes to
    let allPhones: [String]   // every number on the card, for matching against Lore users
}

/// Reads the device address book and produces normalized phone numbers
/// for matching against registered Lore users.
struct ContactSync {

    static func permissionStatus() -> ContactPermission {
        #if DEBUG
        // Simulator tests (`-LoreFakeContacts`): a made-up address book, with access already on.
        if FakeServer.contacts != nil { return .granted }
        #endif
        return access(CNContactStore.authorizationStatus(for: .contacts))
    }

    static func access(_ status: CNAuthorizationStatus) -> ContactPermission {
        if #available(iOS 18.0, *), status == .limited { return .limited }
        switch status {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    static func requestAccess() async -> Bool {
        #if DEBUG
        if FakeServer.contacts != nil { return true }
        #endif
        let store = CNContactStore()
        return (try? await store.requestAccess(for: .contacts)) ?? false
    }

    /// Returns a de-duplicated set of normalized phone numbers from all contacts.
    /// We generate a few normalized variants per number to maximize match rate
    /// against however users stored their own phone at signup.
    static func fetchNormalizedPhones() async -> [String] {
        #if DEBUG
        if let fake = FakeServer.contacts { return normalizedPhones(of: fake) }
        #endif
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
        return inOrder(phones)
    }

    /// Returns every contact that has a phone number, sorted by name, for the
    /// invite list. A mobile number is preferred as the one to text.
    static func fetchContacts() async -> [DeviceContact] {
        #if DEBUG
        if let fake = FakeServer.contacts { return fake }
        #endif
        return await withCheckedContinuation { (cont: CheckedContinuation<[DeviceContact], Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let store = CNContactStore()
                let keys: [CNKeyDescriptor] = [
                    CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                    CNContactPhoneNumbersKey as CNKeyDescriptor
                ]
                let request = CNContactFetchRequest(keysToFetch: keys)
                let mobileLabels: Set<String> = [CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone]

                var out: [DeviceContact] = []
                do {
                    try store.enumerateContacts(with: request) { contact, _ in
                        let numbers = contact.phoneNumbers
                        let best = numbers.first { mobileLabels.contains($0.label ?? "") } ?? numbers.first
                        guard let phone = best?.value.stringValue, !phone.isEmpty else { return }
                        let name = CNContactFormatter.string(from: contact, style: .fullName)?
                            .trimmingCharacters(in: .whitespaces) ?? ""
                        out.append(DeviceContact(id: contact.identifier,
                                                 name: name.isEmpty ? phone : name,
                                                 phone: phone,
                                                 allPhones: numbers.map { $0.value.stringValue }))
                    }
                } catch { /* ignore, return what we have */ }
                out.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                cont.resume(returning: out)
            }
        }
    }

    /// Every match candidate for a set of contacts, de-duplicated, with the spellings of one
    /// number (same last 10 digits) next to each other. match_contacts takes 300 strings a call
    /// and its daily cap counts a number once per call however it's spelled
    /// (20261217233000_match_contacts_count_numbers.sql), so keeping a number's spellings in one
    /// batch keeps it from being counted twice.
    static func normalizedPhones(of contacts: [DeviceContact]) -> [String] {
        var phones = Set<String>()
        for contact in contacts {
            for number in contact.allPhones {
                phones.formUnion(normalizeVariants(number))
            }
        }
        return inOrder(phones)
    }

    /// The spellings of one number together (see `normalizedPhones(of:)`).
    static func inOrder(_ phones: Set<String>) -> [String] {
        phones.sorted { a, b in
            let ka = String(a.filter { $0.isNumber }.suffix(10))
            let kb = String(b.filter { $0.isNumber }.suffix(10))
            return ka != kb ? ka < kb : a < b
        }
    }

    /// Drops contacts whose number belongs to someone already on Lore,
    /// so the invite list only offers people who still need one.
    static func contacts(_ contacts: [DeviceContact], notMatching lorePhones: [String]) -> [DeviceContact] {
        guard !lorePhones.isEmpty else { return contacts }
        var taken = Set(lorePhones)
        for phone in lorePhones { taken.formUnion(normalizeVariants(phone)) }
        return contacts.filter { contact in
            !contact.allPhones.contains { !taken.isDisjoint(with: normalizeVariants($0)) }
        }
    }

    /// The contacts to offer an invite: everyone except people already on Lore and you.
    /// A match's `matchedPhone` is the number we sent that found them; servers without
    /// that column (before BB-16) fall back to `phone`, which match_contacts never
    /// fills, so only your own number is left out there, as before.
    static func invitableContacts(_ contacts: [DeviceContact], matches: [SBProfile],
                                  myPhone: String? = nil) -> [DeviceContact] {
        var onLore = matches.compactMap { $0.matchedPhone ?? $0.phone }
        if let myPhone { onLore.append(myPhone) }
        return ContactSync.contacts(contacts, notMatching: onLore)
    }

    /// Produces match candidates: digits-only, last-10, and +1 E.164 forms.
    static func normalizeVariants(_ raw: String) -> [String] {
        let digits = raw.filter { $0.isNumber }
        guard digits.count >= 7 else { return [] }
        var out = Set<String>()
        out.insert(digits)
        let hasPlus = raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("+")
        // Only a US number: ten digits, or eleven with the 1. The last ten of +44 7700 900123 are a
        // number in the US too, and somebody else's.
        if digits.count == 10 && !hasPlus || digits.count == 11 && digits.hasPrefix("1") {
            let last10 = String(digits.suffix(10))
            out.insert(last10)
            out.insert("+1\(last10)")           // US E.164
            out.insert("1\(last10)")
        }
        if hasPlus { out.insert("+\(digits)") }  // already E.164
        return Array(out)
    }
}
