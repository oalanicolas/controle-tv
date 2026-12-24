import Foundation
import Security

/// Stores cloud Personal Access Tokens and TV pairing credentials in the iOS Keychain (never in UserDefaults).
enum KeychainStore {
    enum Account: String {
        case smartThingsPAT = "smartthings.pat"
        case smartThingsOAuth = "smartthings.oauth"
        case lgThinQPAT = "lgthinq.pat"
    }

    private static let service = "com.alanicolas.controletv.cloud"

    @discardableResult
    static func save(_ value: String, for account: Account) -> Bool {
        save(value, service: service, account: account.rawValue)
    }

    static func read(_ account: Account) -> String? {
        read(service: service, account: account.rawValue)
    }

    @discardableResult
    static func delete(_ account: Account) -> Bool {
        delete(service: service, account: account.rawValue)
    }

    // MARK: - Generic items

    @discardableResult
    static func save(_ value: String, service: String, account: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return delete(service: service, account: account) }
        let data = Data(trimmed.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    static func read(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty else { return nil }
        return value
    }

    @discardableResult
    static func delete(service: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
