import Foundation
import SwiftUI

/// Holds cloud account state (SmartThings / LG ThinQ). Tokens live in the Keychain only.
@MainActor
final class CloudAccounts: ObservableObject {
    @Published private(set) var smartThingsConnected = false
    @Published private(set) var lgThinQConnected = false
    @Published var smartThingsTVs: [CloudTVCandidate] = []
    @Published var lgThinQTVs: [CloudTVCandidate] = []
    @Published var smartThingsMessage: String?
    @Published var lgThinQMessage: String?
    @Published var isBusySmartThings = false
    @Published var isBusyLG = false

    let isDemo: Bool

    init(demo: Bool = false) {
        self.isDemo = demo
        if demo {
            smartThingsConnected = true
            lgThinQConnected = false
        } else {
            smartThingsConnected = KeychainStore.read(.smartThingsPAT) != nil
            lgThinQConnected = KeychainStore.read(.lgThinQPAT) != nil
        }
    }

    var smartThingsToken: String? { isDemo ? nil : KeychainStore.read(.smartThingsPAT) }
    var lgThinQToken: String? { isDemo ? nil : KeychainStore.read(.lgThinQPAT) }

    func hasToken(for provider: TVCloudProvider) -> Bool {
        if isDemo { return provider == .smartThings }
        switch provider {
        case .smartThings: return smartThingsConnected
        case .lgThinQ: return lgThinQConnected
        }
    }

    /// Saves the SmartThings PAT after verifying it, then returns the TVs found in the account.
    func connectSmartThings(pat: String, store: TVStore) async {
        let token = pat.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            smartThingsMessage = "Cole o token do SmartThings."
            return
        }
        isBusySmartThings = true
        defer { isBusySmartThings = false }
        do {
            let tvs = try await SmartThingsClient(token: token).listTVs()
            KeychainStore.save(token, for: .smartThingsPAT)
            smartThingsConnected = true
            smartThingsTVs = tvs
            store.mergeCloudTVs(tvs)
            smartThingsMessage = tvs.isEmpty
                ? "Conectado, mas nenhuma TV foi encontrada nesta conta SmartThings."
                : "Conectado · \(tvs.count) TV(s) encontrada(s)."
        } catch {
            smartThingsMessage = (error as? CloudError)?.errorDescription ?? "Não foi possível conectar ao SmartThings."
        }
    }

    func refreshSmartThings(store: TVStore) async {
        guard let token = smartThingsToken else { return }
        isBusySmartThings = true
        defer { isBusySmartThings = false }
        do {
            let tvs = try await SmartThingsClient(token: token).listTVs()
            smartThingsTVs = tvs
            store.mergeCloudTVs(tvs)
            smartThingsMessage = "\(tvs.count) TV(s) na conta SmartThings."
        } catch {
            smartThingsMessage = (error as? CloudError)?.errorDescription ?? "Falha ao buscar TVs."
        }
    }

    func disconnectSmartThings(store: TVStore) {
        KeychainStore.delete(.smartThingsPAT)
        smartThingsConnected = false
        smartThingsTVs = []
        smartThingsMessage = nil
        store.unlinkCloud(provider: .smartThings)
    }

    func connectLGThinQ(pat: String, store: TVStore) async {
        let token = pat.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            lgThinQMessage = "Cole o token do LG ThinQ."
            return
        }
        isBusyLG = true
        defer { isBusyLG = false }
        do {
            let client = LGThinQClient(token: token)
            let total = try await client.validate()
            let tvs = try await client.listTVs()
            KeychainStore.save(token, for: .lgThinQPAT)
            lgThinQConnected = true
            lgThinQTVs = tvs
            store.mergeCloudTVs(tvs)
            if tvs.isEmpty {
                lgThinQMessage = "Conectado (\(total) aparelho(s) na conta), mas nenhuma TV LG apareceu. A API LG ThinQ Connect hoje lista principalmente eletrodomésticos; para TVs LG use o Wi-Fi local."
            } else {
                lgThinQMessage = "Conectado · \(tvs.count) TV(s) encontrada(s)."
            }
        } catch {
            lgThinQMessage = (error as? CloudError)?.errorDescription ?? "Não foi possível conectar ao LG ThinQ."
        }
    }

    func disconnectLGThinQ(store: TVStore) {
        KeychainStore.delete(.lgThinQPAT)
        lgThinQConnected = false
        lgThinQTVs = []
        lgThinQMessage = nil
        store.unlinkCloud(provider: .lgThinQ)
    }
}
