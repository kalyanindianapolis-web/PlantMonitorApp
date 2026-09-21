import Foundation
import Security

/// Minimal Keychain wrapper for the Supabase anon key.
/// We never persist the key in UserDefaults or hardcode it.
enum KeychainStore {
    private static let service = "com.plantmonitor.supabase"
    private static let account = "supabase-anon-key"

    /// Returns the `SecItemAdd` status so callers can report a failure instead of
    /// silently ending up with no key — which otherwise surfaces as a misleading
    /// "key is missing" error on the next request.
    @discardableResult
    static func saveKey(_ key: String) -> OSStatus {
        let data = Data(key.utf8)
        // Delete any existing item first so SecItemAdd doesn't fail with errSecDuplicateItem.
        SecItemDelete(baseQuery as CFDictionary)
        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(query as CFDictionary, nil)
    }

    static func loadKey() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func deleteKey() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    static var hasKey: Bool { loadKey()?.isEmpty == false }

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
