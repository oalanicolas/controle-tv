import Foundation

@MainActor
final class TVStore: ObservableObject {
    @Published private(set) var savedTVs: [TVDevice] = []
    @Published var selectedTVId: UUID?

    private let defaults: UserDefaults
    private let savedTVsKey = "com.alanicolas.controletv.savedTVs.v1"
    private let selectedTVKey = "com.alanicolas.controletv.selectedTVId.v1"

    private let tokens: TVTokenStore
    /// TVs whose v1.1 token could not be moved to the Keychain yet; retried on the next launch.
    private var unmigratedTokenIds = Set<UUID>()

    init(defaults: UserDefaults = .standard, tokens: TVTokenStore = KeychainTVTokenStore()) {
        self.defaults = defaults
        self.tokens = tokens
        load()
    }

    var selectedTV: TVDevice? {
        guard let selectedTVId else { return savedTVs.first }
        return savedTVs.first(where: { $0.id == selectedTVId }) ?? savedTVs.first
    }

    func upsert(_ device: TVDevice, select: Bool = false) {
        if let idx = savedIndex(matching: device) {
            var existing = savedTVs[idx]
            // Keep the name the user gave when the same TV shows up again in a scan.
            if existing.id == device.id { existing.name = device.name }
            if let networkId = device.networkId { existing.networkId = networkId }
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
                saveToken(token, for: existing.id)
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
            if let token = device.authToken, !token.isEmpty {
                saveToken(token, for: device.id)
            }
            if select || selectedTVId == nil {
                selectedTVId = device.id
            }
        }
        persist()
    }

    /// Finds the saved entry for a TV, preferring its identity over the IP address, which can be reassigned.
    private func savedIndex(matching device: TVDevice) -> Int? {
        if let idx = savedTVs.firstIndex(where: { $0.id == device.id }) { return idx }
        if let cid = device.cloudDeviceId, !cid.isEmpty,
           let idx = savedTVs.firstIndex(where: { $0.cloudDeviceId == cid }) { return idx }
        if let idx = savedTVs.firstIndex(where: { $0.isSameTV(as: device) == true }) { return idx }
        guard device.hasLocalAddress else { return nil }
        return savedTVs.firstIndex { $0.ipAddress == device.ipAddress && $0.isSameTV(as: device) == nil }
    }

    func savedTV(matching device: TVDevice) -> TVDevice? {
        savedIndex(matching: device).map { savedTVs[$0] }
    }

    func updateAddress(for deviceId: UUID, ip: String) {
        guard let idx = savedTVs.firstIndex(where: { $0.id == deviceId }) else { return }
        savedTVs[idx].ipAddress = ip
        persist()
    }

    func fillNetworkId(for deviceId: UUID, networkId: String) {
        guard let idx = savedTVs.firstIndex(where: { $0.id == deviceId }), savedTVs[idx].networkId == nil else { return }
        savedTVs[idx].networkId = networkId
        persist()
    }

    func updateToken(for deviceId: UUID, token: String) {
        guard let idx = savedTVs.firstIndex(where: { $0.id == deviceId }) else { return }
        savedTVs[idx].authToken = token
        saveToken(token, for: deviceId)
        savedTVs[idx].lastConnected = Date()
        persist()
    }

    func clearToken(for deviceId: UUID) {
        guard let idx = savedTVs.firstIndex(where: { $0.id == deviceId }) else { return }
        savedTVs[idx].authToken = nil
        removeToken(for: deviceId)
        persist()
    }

    /// Fills in the MAC address reported by the TV, without replacing one typed by the user.
    func fillMACAddress(for deviceId: UUID, mac: String) {
        guard let idx = savedTVs.firstIndex(where: { $0.id == deviceId }),
              (savedTVs[idx].macAddress ?? "").isEmpty else { return }
        savedTVs[idx].macAddress = mac
        persist()
    }

    private func saveToken(_ token: String, for id: UUID) {
        if tokens.save(token, for: id) { unmigratedTokenIds.remove(id) }
    }

    private func removeToken(for id: UUID) {
        tokens.delete(for: id)
        unmigratedTokenIds.remove(id)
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
        if savedTVs[idx].brand != brand {
            // A different brand is a different TV: its key, certificate and identity do not apply.
            savedTVs[idx].authToken = nil
            savedTVs[idx].networkId = nil
            removeToken(for: id)
            LocalNetworkTLSDelegate.resetPin(for: id.uuidString, defaults: defaults)
        }
        savedTVs[idx].brand = brand
        savedTVs[idx].macAddress = (trimmedMAC?.isEmpty ?? true) ? nil : trimmedMAC
        persist()
    }

    func delete(id: UUID) {
        savedTVs.removeAll(where: { $0.id == id })
        removeToken(for: id)
        LocalNetworkTLSDelegate.resetPin(for: id.uuidString, defaults: defaults)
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
        if let data = defaults.data(forKey: savedTVsKey),
           let decoded = try? JSONDecoder().decode([TVDevice].self, from: data) {
            savedTVs = decoded
            restoreTokens()
            LocalNetworkTLSDelegate.migrateHostPins(
                to: decoded.map { ($0.id.uuidString, $0.ipAddress) }, defaults: defaults
            )
        }
        if let idStr = defaults.string(forKey: selectedTVKey),
           let uuid = UUID(uuidString: idStr) {
            selectedTVId = uuid
        }
    }

    /// Reads credentials from the Keychain, moving the ones v1.1 kept in UserDefaults.
    private func restoreTokens() {
        var foundLegacyToken = false
        for idx in savedTVs.indices {
            let id = savedTVs[idx].id
            if let legacy = savedTVs[idx].authToken, !legacy.isEmpty {
                foundLegacyToken = true
                if !tokens.save(legacy, for: id) { unmigratedTokenIds.insert(id) }
            } else {
                savedTVs[idx].authToken = tokens.token(for: id)
            }
        }
        if foundLegacyToken { persist() }
    }

    func persist() {
        let sanitized = savedTVs.map { tv -> TVDevice in
            guard !unmigratedTokenIds.contains(tv.id) else { return tv }
            var copy = tv
            copy.authToken = nil
            return copy
        }
        if let data = try? JSONEncoder().encode(sanitized) {
            defaults.set(data, forKey: savedTVsKey)
        }
        if let selectedTVId {
            defaults.set(selectedTVId.uuidString, forKey: selectedTVKey)
        } else {
            defaults.removeObject(forKey: selectedTVKey)
        }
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
        removed.forEach { removeToken(for: $0) }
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
