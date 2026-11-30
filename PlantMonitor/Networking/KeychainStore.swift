import Foundation
import Security

/// Minimal Keychain wrapper. Originally just the Supabase anon key; generalized to
/// arbitrary accounts so the auth session (access/refresh token JSON) can live here
/// too without a second wrapper type. We never persist secrets in UserDefaults or
/// hardcode them.
enum KeychainStore {
    private static let service = "com.plantmonitor.supabase"
    private static let anonKeyAccount = "supabase-anon-key"

    /// Returns the `SecItemAdd` status so callers can report a failure instead of
    /// silently ending up with no key — which otherwise surfaces as a misleading
    /// "key is missing" error on the next request.
    @discardableResult
    static func saveKey(_ key: String) -> OSStatus {
        save(key, account: anonKeyAccount)
    }

    static func loadKey() -> String? {
        load(account: anonKeyAccount)
    }

    static func deleteKey() {
        delete(account: anonKeyAccount)
    }

    static var hasKey: Bool { loadKey()?.isEmpty == false }

    @discardableResult
    static func save(_ value: String, account: String) -> OSStatus {
        let data = Data(value.utf8)
        // Delete any existing item first so SecItemAdd doesn't fail with errSecDuplicateItem.
        SecItemDelete(baseQuery(account: account) as CFDictionary)
        var query = baseQuery(account: account)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(query as CFDictionary, nil)
    }

    static func load(account: String) -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
