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

    /// Items live in the access group shared with the widgets; builds without it use the app's own group.
    private static func query(_ service: String, _ account: String, group: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    @discardableResult
    static func save(_ value: String, service: String, account: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return delete(service: service, account: account) }
        let data = Data(trimmed.utf8)
        if let group = AppGroup.sharedKeychainAccessGroup,
           upsert(data, query(service, account, group: group)) { return true }
        return upsert(data, query(service, account, group: nil))
    }

    private static func upsert(_ data: Data, _ query: [String: Any]) -> Bool {
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        return SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    static func read(service: String, account: String) -> String? {
        guard let group = AppGroup.sharedKeychainAccessGroup else {
            return readValue(query(service, account, group: nil))
        }
        if let shared = readValue(query(service, account, group: group)) { return shared }
        guard let legacy = readValue(query(service, account, group: nil)) else { return nil }
        // Saved before the widgets existed: copy it to where they can read it.
        _ = upsert(Data(legacy.utf8), query(service, account, group: group))
        return legacy
    }

    private static func readValue(_ base: [String: Any]) -> String? {
        var query = base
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
    static func delete(service: String, account: String) -> Bool {
        var ok = true
        if let group = AppGroup.sharedKeychainAccessGroup {
            let status = SecItemDelete(query(service, account, group: group) as CFDictionary)
            ok = [errSecSuccess, errSecItemNotFound, errSecMissingEntitlement].contains(status)
        }
        let status = SecItemDelete(query(service, account, group: nil) as CFDictionary)
        return ok && (status == errSecSuccess || status == errSecItemNotFound)
    }
}
