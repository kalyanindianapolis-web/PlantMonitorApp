import Foundation
import Security

/// Minimal Keychain wrapper for the single HA long-lived access token.
/// We never persist the token in UserDefaults or hardcode it.
enum KeychainStore {
    private static let service = "com.plantmonitor.homeassistant"
    private static let account = "ha-long-lived-token"

    static func saveToken(_ token: String) {
        let data = Data(token.utf8)
        // Delete any existing item first so SecItemAdd doesn't fail with errSecDuplicateItem.
        SecItemDelete(baseQuery as CFDictionary)
        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(query as CFDictionary, nil)
    }

    static func loadToken() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func deleteToken() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    static var hasToken: Bool { loadToken()?.isEmpty == false }

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
