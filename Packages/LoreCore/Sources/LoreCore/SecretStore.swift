import Foundation
import Security

/// Where Lore keeps small secrets: the session's tokens and a password reset's code verifier.
/// `KeychainStore` in the app; tests pass an in-memory fake.
public protocol SecretStore: AnyObject {
    /// The stored bytes, or nil when there are none. Throws when the store can't say, for example
    /// before the phone's first unlock after a restart. Callers must not read that as "signed out".
    func read(_ key: String) throws -> Data?
    func write(_ data: Data, for key: String) throws
    /// Deleting something that isn't there is not an error.
    func delete(_ key: String) throws
}

/// A Keychain call that didn't work. Carries only the status code, never a value.
public struct SecretStoreError: Error, Equatable {
    public let status: Int32
    public init(status: Int32) { self.status = status }
}

/// The iOS Keychain. Items are readable from the first unlock after a restart, also while the
/// phone is locked (background refreshes need them), and never leave this phone: they aren't in
/// backups that restore to another device, and they don't sync to iCloud.
public final class KeychainStore: SecretStore {
    private let service: String

    public init(service: String = "com.noahbutler.LoreApp.session") {
        self.service = service
    }

    private func query(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: service,
         kSecAttrAccount: key]
    }

    public func read(_ key: String) throws -> Data? {
        var q = query(key)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        switch status {
        case errSecSuccess: return out as? Data
        case errSecItemNotFound: return nil
        default: throw SecretStoreError(status: status)
        }
    }

    /// Updates in place, and adds only when there is nothing to update. Never deletes first: a
    /// failed add after a delete would lose the session.
    public func write(_ data: Data, for key: String) throws {
        let values: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query(key) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            let item = query(key).merging(values) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SecretStoreError(status: status) }
    }

    public func delete(_ key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError(status: status)
        }
    }
}
