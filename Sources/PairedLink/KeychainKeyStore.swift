import Foundation
import Security

/// Where pairing keys are kept. The Keychain in an app, a dictionary in tests.
public protocol KeyStoring {
    func load(account: String) -> PairingKey?
    func save(_ key: PairingKey, account: String) throws
    func delete(account: String)
}

/// Stores one pairing key per account as a generic password in the Keychain.
public struct KeychainKeyStore: KeyStoring {
    public let service: String
    /// `kSecAttrAccessible` for new items, or nil for the system default. On iOS,
    /// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` lets a reconnect in the
    /// background read the key and never copies it to another device.
    public let accessibility: CFString?

    public init(service: String, accessibility: CFString? = nil) {
        self.service = service
        self.accessibility = accessibility
    }

    public func load(account: String) -> PairingKey? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return PairingKey(data: data)
    }

    /// Updates the item in place when it exists, so macOS keeps its access list
    /// (and the "Always Allow" choice) and there is never a duplicate-item error.
    public func save(_ key: PairingKey, account: String) throws {
        var status = SecItemUpdate(
            base(account) as CFDictionary,
            [kSecValueData as String: key.data] as CFDictionary)
        if status == errSecItemNotFound {
            var query = base(account)
            query[kSecValueData as String] = key.data
            if let accessibility {
                query[kSecAttrAccessible as String] = accessibility
            }
            status = SecItemAdd(query as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    public func delete(account: String) {
        SecItemDelete(base(account) as CFDictionary)
    }

    private func base(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
