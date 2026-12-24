import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

@MainActor
final class TVStore: ObservableObject {
    @Published private(set) var savedTVs: [TVDevice] = []
    @Published var selectedTVId: UUID?

    private let defaults: UserDefaults
    private let useSharedMirror: Bool
    static let savedTVsKey = "com.alanicolas.controletv.savedTVs.v1"
    static let selectedTVKey = "com.alanicolas.controletv.selectedTVId.v1"
    private let savedTVsKey = TVStore.savedTVsKey
    private let selectedTVKey = TVStore.selectedTVKey

    init(defaults: UserDefaults = AppGroup.defaults, migrateStandard: Bool = true) {
        self.defaults = defaults
        self.useSharedMirror = migrateStandard
        if migrateStandard && defaults !== UserDefaults.standard {
            Self.migrateIfNeeded(from: .standard, to: defaults)
        }
        load()
    }

    /// One-time migration of saved TVs and selection from standard UserDefaults into the App Group container.
    static func migrateIfNeeded(from source: UserDefaults, to destination: UserDefaults) {
        guard destination.data(forKey: savedTVsKey) == nil,
              let legacyData = source.data(forKey: savedTVsKey) else {
            return
        }
        destination.set(legacyData, forKey: savedTVsKey)
        if destination.string(forKey: selectedTVKey) == nil,
           let legacySelected = source.string(forKey: selectedTVKey) {
            destination.set(legacySelected, forKey: selectedTVKey)
        }
    }

    var selectedTV: TVDevice? {
        guard let selectedTVId else { return savedTVs.first }
        return savedTVs.first(where: { $0.id == selectedTVId }) ?? savedTVs.first
    }

    func upsert(_ device: TVDevice, select: Bool = false) {
        if let idx = savedTVs.firstIndex(where: { existing in
            if existing.id == device.id { return true }
            if device.hasLocalAddress && existing.ipAddress == device.ipAddress { return true }
            if let cid = device.cloudDeviceId, !cid.isEmpty, existing.cloudDeviceId == cid { return true }
            return false
        }) {
            var existing = savedTVs[idx]
            existing.name = device.name
            existing.brand = device.brand
            if device.hasLocalAddress {
                existing.ipAddress = device.ipAddress
            }
            if let cid = device.cloudDeviceId, !cid.isEmpty {
                existing.cloudDeviceId = cid
                existing.cloudProvider = device.cloudProvider ?? existing.cloudProvider
            }
            if let mac = device.macAddress, !mac.isEmpty {
                existing.macAddress = mac
            }
            if let model = device.modelName, !model.isEmpty {
                existing.modelName = model
            }
            if let token = device.authToken, !token.isEmpty {
                existing.authToken = token
            }
            if let last = device.lastConnected {
                existing.lastConnected = last
            }
            savedTVs[idx] = existing
            if select {
                selectedTVId = existing.id
            }
        } else {
            savedTVs.append(device)
            if select || selectedTVId == nil {
                selectedTVId = device.id
            }
        }
        persist()
    }

    func updateToken(for deviceId: UUID, token: String) {
        guard let idx = savedTVs.firstIndex(where: { $0.id == deviceId }) else { return }
        savedTVs[idx].authToken = token
        savedTVs[idx].lastConnected = Date()
        persist()
    }

    func clearToken(for deviceId: UUID) {
        guard let idx = savedTVs.firstIndex(where: { $0.id == deviceId }) else { return }
        savedTVs[idx].authToken = nil
        persist()
    }

    func markDemoCloudLinked() {
        guard let idx = savedTVs.firstIndex(where: { $0.id == selectedTVId }) else { return }
        savedTVs[idx].cloudDeviceId = "demo-cloud-device"
        savedTVs[idx].cloudProvider = .smartThings
    }

    func markConnected(for deviceId: UUID) {
        guard let idx = savedTVs.firstIndex(where: { $0.id == deviceId }) else { return }
        savedTVs[idx].lastConnected = Date()
        persist()
    }

    func updateDetails(id: UUID, name: String, ipAddress: String, brand: TVBrand, macAddress: String?) {
        guard let idx = savedTVs.firstIndex(where: { $0.id == id }) else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedIP = ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMAC = macAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        savedTVs[idx].name = trimmedName.isEmpty ? savedTVs[idx].name : trimmedName
        if !trimmedIP.isEmpty {
            savedTVs[idx].ipAddress = trimmedIP
        }
        savedTVs[idx].brand = brand
        savedTVs[idx].macAddress = (trimmedMAC?.isEmpty ?? true) ? nil : trimmedMAC
        persist()
    }

    func delete(id: UUID) {
        savedTVs.removeAll(where: { $0.id == id })
        if selectedTVId == id {
            selectedTVId = savedTVs.first?.id
        }
        persist()
    }

    func select(_ device: TVDevice) {
        if !savedTVs.contains(where: { $0.id == device.id }) {
            upsert(device, select: true)
        } else {
            selectedTVId = device.id
            persist()
        }
    }

    /// Cycles the active TV to the next saved TV (used by interactive widgets).
    @discardableResult
    func cycleSelectedTV() -> TVDevice? {
        guard !savedTVs.isEmpty else { return nil }
        if savedTVs.count == 1 {
            selectedTVId = savedTVs[0].id
            persist()
            return savedTVs[0]
        }
        let currentIdx = savedTVs.firstIndex(where: { $0.id == selectedTVId }) ?? 0
        let next = savedTVs[(currentIdx + 1) % savedTVs.count]
        selectedTVId = next.id
        persist()
        return next
    }

    func loadDemoDevices() {
        let samsung = TVDevice(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111") ?? UUID(),
            name: "Sala",
            brand: .samsung,
            ipAddress: "192.168.1.42",
            macAddress: "AA:BB:CC:11:22:33",
            modelName: "Samsung QLED 65 pol.",
            authToken: "demo-token",
            lastConnected: Date()
        )
        let lg = TVDevice(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222") ?? UUID(),
            name: "Quarto",
            brand: .lg,
            ipAddress: "192.168.1.58",
            macAddress: "DD:EE:FF:44:55:66",
            modelName: "LG OLED C3",
            authToken: "demo-client-key",
            lastConnected: Date().addingTimeInterval(-3600)
        )
        savedTVs = [samsung, lg]
        selectedTVId = samsung.id
    }

    private func load() {
        if useSharedMirror, let shared = AppGroup.loadSharedTVState(), !shared.savedTVs.isEmpty {
            savedTVs = shared.savedTVs
            selectedTVId = shared.selectedTVId ?? shared.savedTVs.first?.id
            return
        }
        if let data = defaults.data(forKey: savedTVsKey),
           let decoded = try? JSONDecoder().decode([TVDevice].self, from: data) {
            savedTVs = decoded
        }
        if let idStr = defaults.string(forKey: selectedTVKey),
           let uuid = UUID(uuidString: idStr) {
            selectedTVId = uuid
        }
        if useSharedMirror && !savedTVs.isEmpty {
            AppGroup.saveSharedTVState(savedTVs: savedTVs, selectedTVId: selectedTVId)
        }
    }

    func persist() {
        if let data = try? JSONEncoder().encode(savedTVs) {
            defaults.set(data, forKey: savedTVsKey)
        }
        if let selectedTVId {
            defaults.set(selectedTVId.uuidString, forKey: selectedTVKey)
        } else {
            defaults.removeObject(forKey: selectedTVKey)
        }
        if useSharedMirror {
            AppGroup.saveSharedTVState(savedTVs: savedTVs, selectedTVId: selectedTVId)
        }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}

extension TVStore {
    /// Links cloud TVs to saved TVs (same brand + similar name) or adds them as cloud-only entries.
    func mergeCloudTVs(_ candidates: [CloudTVCandidate]) {
        for c in candidates {
            if savedTVs.contains(where: { $0.cloudDeviceId == c.id }) { continue }
            let normalized = Self.normalize(c.name)
            if let idx = savedTVs.firstIndex(where: { tv in
                guard tv.brand == c.brand, !tv.hasCloudLink else { return false }
                let n = Self.normalize(tv.name)
                return !n.isEmpty && (normalized.contains(n) || n.contains(normalized))
            }) {
                savedTVs[idx].cloudDeviceId = c.id
                savedTVs[idx].cloudProvider = c.provider
            } else {
                savedTVs.append(TVDevice(
                    name: c.name,
                    brand: c.brand,
                    ipAddress: "",
                    modelName: c.modelName,
                    cloudDeviceId: c.id,
                    cloudProvider: c.provider
                ))
            }
        }
        if selectedTVId == nil { selectedTVId = savedTVs.first?.id }
        persist()
    }

    /// Removes cloud links for one provider (keeps TVs that still have a local IP).
    func unlinkCloud(provider: TVCloudProvider) {
        for idx in savedTVs.indices where savedTVs[idx].cloudProvider == provider {
            savedTVs[idx].cloudDeviceId = nil
            savedTVs[idx].cloudProvider = nil
        }
        let removed = Set(savedTVs.filter { !$0.hasLocalAddress && !$0.hasCloudLink }.map(\.id))
        savedTVs.removeAll { removed.contains($0.id) }
        if let sel = selectedTVId, removed.contains(sel) { selectedTVId = savedTVs.first?.id }
        persist()
    }

    func linkCloud(tvID: UUID, candidate: CloudTVCandidate) {
        guard let idx = savedTVs.firstIndex(where: { $0.id == tvID }) else { return }
        savedTVs[idx].cloudDeviceId = candidate.id
        savedTVs[idx].cloudProvider = candidate.provider
        persist()
    }

    func cloudLinkedCount(provider: TVCloudProvider) -> Int {
        savedTVs.filter { $0.cloudProvider == provider && $0.hasCloudLink }.count
    }

    static func normalize(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .replacingOccurrences(of: "[tv]", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}
