import Foundation
import Security

/// Shared container used by the main app, Home Screen widgets, Live Activity, and Control Center controls.
/// Mirrors state in the shared Keychain access group (kSecAttrAccessibleAfterFirstUnlock) so the app and
/// widget extension stay in sync on-device even while the iPhone is locked and even with wildcard team profiles.
enum AppGroup {
    static let id = "group.com.alanicolas.controletv"
    static let keychainSuffix = "com.alanicolas.controletv.shared"
    private static let mirrorService = "com.alanicolas.controletv.sharedstate"

    static var defaults: UserDefaults {
        UserDefaults(suiteName: id) ?? .standard
    }

    static var sharedKeychainAccessGroup: String? {
        guard let prefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String,
              !prefix.isEmpty,
              !prefix.contains("$(") else {
            return nil
        }
        return prefix + keychainSuffix
    }

    // MARK: - Shared Keychain Data Mirror (works across App + Widget + Lock Screen)

    static func writeSharedData(_ data: Data, key: String) {
        guard let group = sharedKeychainAccessGroup else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: mirrorService,
            kSecAttrAccount as String: key,
            kSecAttrAccessGroup as String: group
        ]
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            _ = SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func readSharedData(key: String) -> Data? {
        guard let group = sharedKeychainAccessGroup else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: mirrorService,
            kSecAttrAccount as String: key,
            kSecAttrAccessGroup as String: group,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return data
    }

    // MARK: - Shared TV State Payload

    struct SharedTVState: Codable {
        var savedTVs: [TVDevice]
        var selectedTVId: UUID?
        var updatedAt: TimeInterval
    }

    static func saveSharedTVState(savedTVs: [TVDevice], selectedTVId: UUID?) {
        let state = SharedTVState(
            savedTVs: savedTVs,
            selectedTVId: selectedTVId,
            updatedAt: Date().timeIntervalSince1970
        )
        if let data = try? JSONEncoder().encode(state) {
            writeSharedData(data, key: "tvState.v1")
        }
    }

    static func loadSharedTVState() -> SharedTVState? {
        guard let data = readSharedData(key: "tvState.v1") else { return nil }
        return try? JSONDecoder().decode(SharedTVState.self, from: data)
    }

    // MARK: - Shared TOFU TLS Pins

    static func saveSharedPins(_ pins: [String: String]) {
        if let data = try? JSONEncoder().encode(pins) {
            writeSharedData(data, key: "tofuPins.v1")
        }
    }

    static func loadSharedPins() -> [String: String]? {
        guard let data = readSharedData(key: "tofuPins.v1") else { return nil }
        return try? JSONDecoder().decode([String: String].self, from: data)
    }

    // MARK: - Widget Feedback & Cached Installed Apps

    static let lastActionKey = "com.alanicolas.controletv.widget.lastAction"
    static let lastActionDateKey = "com.alanicolas.controletv.widget.lastActionDate"
    static let installedAppsPrefix = "com.alanicolas.controletv.installedApps."

    struct WidgetActionRecord: Codable {
        var label: String
        var timestamp: TimeInterval
    }

    /// Last play/pause sent by a widget, for TVs that do not report what is playing.
    static var widgetPaused: Bool {
        get { defaults.bool(forKey: "com.alanicolas.controletv.widget.paused") }
        set { defaults.set(newValue, forKey: "com.alanicolas.controletv.widget.paused") }
    }

    static func recordWidgetAction(_ label: String, defaults: UserDefaults = AppGroup.defaults) {
        let now = Date().timeIntervalSince1970
        defaults.set(label, forKey: lastActionKey)
        defaults.set(now, forKey: lastActionDateKey)
        if let data = try? JSONEncoder().encode(WidgetActionRecord(label: label, timestamp: now)) {
            writeSharedData(data, key: "lastWidgetAction.v1")
        }
    }

    static func recentWidgetAction(maxAge: TimeInterval = 5, defaults: UserDefaults = AppGroup.defaults) -> String? {
        if let data = readSharedData(key: "lastWidgetAction.v1"),
           let rec = try? JSONDecoder().decode(WidgetActionRecord.self, from: data),
           Date().timeIntervalSince1970 - rec.timestamp <= maxAge {
            return rec.label
        }
        guard let label = defaults.string(forKey: lastActionKey), !label.isEmpty else { return nil }
        let ts = defaults.double(forKey: lastActionDateKey)
        guard ts > 0, Date().timeIntervalSince1970 - ts <= maxAge else { return nil }
        return label
    }

    static func saveInstalledApps(_ apps: [TVInstalledApp], for tvId: UUID, defaults: UserDefaults = AppGroup.defaults) {
        let payload = apps.map { ["id": $0.id, "name": $0.name] }
        defaults.set(payload, forKey: installedAppsPrefix + tvId.uuidString)
        if let data = try? JSONEncoder().encode(payload) {
            writeSharedData(data, key: "installedApps." + tvId.uuidString)
        }
    }

    static func loadInstalledApps(for tvId: UUID, defaults: UserDefaults = AppGroup.defaults) -> [TVInstalledApp] {
        if let data = readSharedData(key: "installedApps." + tvId.uuidString),
           let raw = try? JSONDecoder().decode([[String: String]].self, from: data) {
            return raw.compactMap { item in
                guard let id = item["id"], let name = item["name"] else { return nil }
                return TVInstalledApp(id: id, name: name, appType: nil)
            }
        }
        guard let raw = defaults.array(forKey: installedAppsPrefix + tvId.uuidString) as? [[String: String]] else {
            return []
        }
        return raw.compactMap { item in
            guard let id = item["id"], let name = item["name"] else { return nil }
            return TVInstalledApp(id: id, name: name, appType: nil)
        }
    }
}
