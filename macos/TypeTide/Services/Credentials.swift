import Foundation
import Security

protocol APIKeyStore {
    func key(for account: String) -> String
    /// Doesn't read the key itself, so macOS never asks for permission.
    func hasKey(for account: String) -> Bool
    /// An empty key deletes the entry. Returns false if the Keychain refused.
    func setKey(_ key: String, for account: String) -> Bool
}

/// One Keychain entry per LLM profile; the account is the profile's id.
struct KeychainKeyStore: APIKeyStore {
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.hansel.blyp",
         kSecAttrAccount as String: account]
    }

    func key(for account: String) -> String {
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    func hasKey(for account: String) -> Bool {
        SecItemCopyMatching(query(account) as CFDictionary, nil) == errSecSuccess
    }

    func setKey(_ key: String, for account: String) -> Bool {
        let base = query(account)
        if key.isEmpty {
            let status = SecItemDelete(base as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(key.utf8)
        let status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
