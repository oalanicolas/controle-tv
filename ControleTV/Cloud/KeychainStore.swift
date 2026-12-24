import Foundation
import Security

/// Stores cloud Personal Access Tokens in the iOS Keychain (never in UserDefaults).
/// Uses kSecAttrAccessibleAfterFirstUnlock and the shared Keychain access group so widgets,
/// Live Activities, and Control Center controls can send commands even while the iPhone is locked.
enum KeychainStore {
    enum Account: String {
        case smartThingsPAT = "smartthings.pat"
        case lgThinQPAT = "lgthinq.pat"
    }

    private static let service = "com.alanicolas.controletv.cloud"

    private static func baseQuery(for account: Account, accessGroup: String?) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue
        ]
        if let accessGroup, !accessGroup.isEmpty {
            q[kSecAttrAccessGroup as String] = accessGroup
        }
        return q
    }

    @discardableResult
    static func save(_ value: String, for account: Account) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return delete(account) }
        let data = Data(trimmed.utf8)

        if let group = AppGroup.sharedKeychainAccessGroup {
            if upsert(data: data, account: account, accessGroup: group) {
                return true
            }
        }
        return upsert(data: data, account: account, accessGroup: nil)
    }

    private static func upsert(data: Data, account: Account, accessGroup: String?) -> Bool {
        let query = baseQuery(for: account, accessGroup: accessGroup)
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    static func read(_ account: Account) -> String? {
        if let group = AppGroup.sharedKeychainAccessGroup,
           let shared = readValue(account: account, accessGroup: group) {
            return shared
        }
        if let legacy = readValue(account: account, accessGroup: nil) {
            // Migrate legacy item into shared group when available so widgets/Lock Screen can read it.
            if let group = AppGroup.sharedKeychainAccessGroup {
                _ = upsert(data: Data(legacy.utf8), account: account, accessGroup: group)
            }
            return legacy
        }
        return nil
    }

    private static func readValue(account: Account, accessGroup: String?) -> String? {
        var query = baseQuery(for: account, accessGroup: accessGroup)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty else { return nil }
        return value
    }

    @discardableResult
    static func delete(_ account: Account) -> Bool {
        var ok = true
        if let group = AppGroup.sharedKeychainAccessGroup {
            let s = SecItemDelete(baseQuery(for: account, accessGroup: group) as CFDictionary)
            ok = ok && (s == errSecSuccess || s == errSecItemNotFound || s == errSecMissingEntitlement)
        }
        let s2 = SecItemDelete(baseQuery(for: account, accessGroup: nil) as CFDictionary)
        return ok && (s2 == errSecSuccess || s2 == errSecItemNotFound)
    }
}
